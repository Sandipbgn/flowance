import { BadRequestException, Injectable } from '@nestjs/common';
import { InjectDataSource } from '@nestjs/typeorm';
import { DataSource } from 'typeorm';
import { AccountsService } from '../accounts/accounts.service';
import { BudgetsService } from '../budgets/budgets.service';
import { assertRange } from '../../common/date-range';
import { fromCents, toCents } from '../../common/money';
import { Period, Range, monthRange, periodRange } from '../../common/period';

const pct = (cur: number, prev: number) => (prev > 0 ? Math.round(((cur - prev) / prev) * 10000) / 100 : null);
const MAX_GROUPS = 500;

type Kind = 'income' | 'expense';
const TABLE: Record<Kind, string> = { income: 'incomes', expense: 'expenses' }; // fixed whitelist, never user input

export interface Insight { type: string; severity: 'info' | 'warning' | 'critical'; message: string; data?: unknown }

/**
 * All aggregation happens in Postgres on numeric (exact) and every statement binds the user id as $1.
 * Sums come back as text and are only turned into numbers (via integer cents) at the edge.
 */
@Injectable()
export class AnalyticsService {
  constructor(
    @InjectDataSource() private readonly ds: DataSource,
    private readonly budgets: BudgetsService,
    private readonly accounts: AccountsService,
  ) {}

  private async sum(userId: string, kind: Kind, r: Range): Promise<number> {
    const [row] = await this.ds.query(
      `SELECT COALESCE(SUM(amount), 0)::text AS s FROM ${TABLE[kind]} WHERE "userId" = $1 AND date BETWEEN $2 AND $3`,
      [userId, r.start, r.end],
    );
    return toCents(row.s);
  }

  private async totals(userId: string, r: Range) {
    const [inc, exp] = await Promise.all([this.sum(userId, 'income', r), this.sum(userId, 'expense', r)]);
    return { cents: { inc, exp }, totalIncome: fromCents(inc), totalExpenses: fromCents(exp), netBalance: fromCents(inc - exp) };
  }

  private async byCategory(userId: string, kind: Kind, r: Range) {
    const rows: { category: string; total: string }[] = await this.ds.query(
      `SELECT category, SUM(amount)::text AS total FROM ${TABLE[kind]}
        WHERE "userId" = $1 AND date BETWEEN $2 AND $3
        GROUP BY category ORDER BY SUM(amount) DESC, category LIMIT ${MAX_GROUPS}`,
      [userId, r.start, r.end],
    );
    return rows.map((x) => ({ category: x.category, total: fromCents(toCents(x.total)) }));
  }

  private async series(userId: string, kind: Kind, r: Range, fmt: 'YYYY-MM' | 'YYYY-MM-DD') {
    const rows: { k: string; s: string }[] = await this.ds.query(
      `SELECT to_char(date, '${fmt}') AS k, SUM(amount)::text AS s FROM ${TABLE[kind]}
        WHERE "userId" = $1 AND date BETWEEN $2 AND $3 GROUP BY 1`,
      [userId, r.start, r.end],
    );
    return rows;
  }

  async dashboard(userId: string, from?: string, to?: string) {
    if (!!from !== !!to) throw new BadRequestException('from and to go together');
    assertRange(from, to, 'from/to');
    const range = from && to ? { start: from, end: to } : periodRange('monthly', new Date());
    const [y, m] = range.end.split('-').map(Number);
    const recent: any[] = await this.ds.query(
      `(SELECT 'income' AS type, id, amount::text AS amount, category, description, date::text AS date, "createdAt" FROM incomes
         WHERE "userId" = $1 AND date BETWEEN $2 AND $3 ORDER BY date DESC, "createdAt" DESC LIMIT 10)
       UNION ALL
       (SELECT 'expense', id, amount::text, category, description, date::text, "createdAt" FROM expenses
         WHERE "userId" = $1 AND date BETWEEN $2 AND $3 ORDER BY date DESC, "createdAt" DESC LIMIT 10)
       ORDER BY date DESC, "createdAt" DESC LIMIT 10`,
      [userId, range.start, range.end],
    );
    const t = await this.totals(userId, range);
    return {
      range,
      totalIncome: t.totalIncome,
      totalExpenses: t.totalExpenses,
      netBalance: t.netBalance,
      recentTransactions: recent.map((r) => ({ ...r, amount: Number(r.amount) })),
      spendingByCategory: await this.byCategory(userId, 'expense', range),
      budgetUsage: await this.budgets.findAll(userId, { month: m, year: y, limit: 100 }),
      accounts: await this.accounts.list(userId), // all-time balances; transfers never enter the income/expense totals above
    };
  }

  async report(userId: string, period: Period, date?: string) {
    const ref = date ? new Date(`${date}T00:00:00Z`) : new Date();
    const range = periodRange(period, ref);
    const prevRange = periodRange(period, ref, -1);
    const [t, pt] = await Promise.all([this.totals(userId, range), this.totals(userId, prevRange)]);
    // yearly → one bucket per month, everything else → one per day
    const fmt = period === 'yearly' ? 'YYYY-MM' : 'YYYY-MM-DD';
    const [si, se] = await Promise.all([this.series(userId, 'income', range, fmt), this.series(userId, 'expense', range, fmt)]);
    const buckets: Record<string, { income: number; expenses: number }> = {};
    si.forEach((r) => ((buckets[r.k] ??= { income: 0, expenses: 0 }).income = fromCents(toCents(r.s))));
    se.forEach((r) => ((buckets[r.k] ??= { income: 0, expenses: 0 }).expenses = fromCents(toCents(r.s))));
    return {
      period,
      range,
      totalIncome: t.totalIncome,
      totalExpenses: t.totalExpenses,
      netBalance: t.netBalance,
      expensesByCategory: await this.byCategory(userId, 'expense', range),
      incomeByCategory: await this.byCategory(userId, 'income', range),
      series: Object.entries(buckets).sort().map(([key, v]) => ({ key, ...v })),
      previous: {
        range: prevRange,
        totalIncome: pt.totalIncome,
        totalExpenses: pt.totalExpenses,
        netBalance: pt.netBalance,
        change: {
          income: pct(t.cents.inc, pt.cents.inc),
          expenses: pct(t.cents.exp, pt.cents.exp),
          netBalance: fromCents(t.cents.inc - t.cents.exp - (pt.cents.inc - pt.cents.exp)),
        },
      },
    };
  }

  /** Budget over/near-limit alerts for one month (>=100% critical, >=80% warning). */
  async budgetAlerts(userId: string, year: number, month: number): Promise<Insight[]> {
    const list = await this.budgets.findAll(userId, { year, month, limit: 100 });
    return list
      .filter((b) => b.percentUsed >= 80)
      .map((b) => {
        const name = b.category ?? 'overall';
        const over = b.percentUsed >= 100;
        return {
          type: over ? 'budget_exceeded' : 'budget_near_limit',
          severity: over ? 'critical' : 'warning',
          message: over
            ? `You are over your ${name} budget by ${fromCents(-toCents(b.remaining))}.`
            : `You have used ${b.percentUsed}% of your ${name} budget.`,
          data: { budgetId: b.id, category: b.category, percentUsed: b.percentUsed },
        } as Insight;
      });
  }

  async insights(userId: string): Promise<Insight[]> {
    const now = new Date();
    const cur = periodRange('monthly', now);
    const [cats, spentC, prevC] = await Promise.all([
      this.byCategory(userId, 'expense', cur),
      this.sum(userId, 'expense', cur),
      this.sum(userId, 'expense', periodRange('monthly', now, -1)),
    ]);
    const out: Insight[] = [];
    if (cats.length) {
      out.push({ type: 'top_category', severity: 'info', message: `Your highest spending category this month is ${cats[0].category} (${cats[0].total}).`, data: cats[0] });
    }
    const spent = fromCents(spentC), prevSpent = fromCents(prevC);
    const change = pct(spentC, prevC);
    if (change !== null) {
      out.push({ type: 'month_over_month', severity: change > 0 ? 'warning' : 'info', message: `Spending is ${Math.abs(change)}% ${change >= 0 ? 'higher' : 'lower'} than last month.`, data: { change, spent, prevSpent } });
    }
    if (spentC > 0) {
      const avg = Math.round(spentC / now.getUTCDate()) / 100;
      out.push({ type: 'average_daily_spending', severity: 'info', message: `You spend ${avg} per day on average this month.`, data: { average: avg } });
    }
    return [...out, ...(await this.budgetAlerts(userId, now.getUTCFullYear(), now.getUTCMonth() + 1))];
  }

  /** Income / expense / net totals for a range, e.g. for a summary reminder. */
  async rangeTotals(userId: string, range: Range) {
    const { totalIncome, totalExpenses, netBalance } = await this.totals(userId, range);
    return { totalIncome, totalExpenses, netBalance };
  }

  /** Legacy shape used by the mobile app: GET /analytics/monthly-summary. */
  async monthlySummary(userId: string, year: number, month: number) {
    const range = monthRange(year, month);
    const [budgets, cats, spentC] = await Promise.all([
      this.budgets.findAll(userId, { year, month, limit: 100 }),
      this.byCategory(userId, 'expense', range),
      this.sum(userId, 'expense', range),
    ]);
    const spentBy = new Map(cats.map((c) => [c.category, c.total]));
    const names = new Set([...spentBy.keys(), ...budgets.map((b) => b.category).filter(Boolean)] as string[]);
    const byCat: Record<string, unknown> = {};
    names.forEach((c) => {
      const spent = toCents(spentBy.get(c) ?? 0);
      const budget = toCents(budgets.find((b) => b.category === c)?.amount ?? 0);
      byCat[c] = { spent: fromCents(spent), budget: fromCents(budget), remaining: fromCents(budget - spent), percentage: budget > 0 ? Math.round((spent * 10000) / budget) / 100 : 0 };
    });
    const overall = budgets.filter((b) => !b.category);
    const totalBudget = (overall.length ? overall : budgets).reduce((t, b) => t + toCents(b.amount), 0);
    return {
      totalSpent: fromCents(spentC),
      totalBudget: fromCents(totalBudget),
      remaining: fromCents(totalBudget - spentC),
      percentage: totalBudget > 0 ? Math.round((spentC * 10000) / totalBudget) / 100 : 0,
      byCategory: byCat,
    };
  }
}
