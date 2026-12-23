import { Injectable } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Between, Repository } from 'typeorm';
import { Expense } from '../expenses/entities/expense.entity';
import { Income } from '../income/entities/income.entity';
import { AccountsService } from '../accounts/accounts.service';
import { BudgetsService } from '../budgets/budgets.service';
import { Period, Range, iso, monthRange, periodRange } from '../../common/period';

const r2 = (n: number) => Math.round(n * 100) / 100;
const sum = (rows: { amount: number }[]) => r2(rows.reduce((t, r) => t + Number(r.amount), 0));
const pct = (cur: number, prev: number) => (prev > 0 ? r2(((cur - prev) / prev) * 100) : null);

function byCategory(rows: { category: string; amount: number }[]) {
  const m = new Map<string, number>();
  rows.forEach((r) => m.set(r.category, (m.get(r.category) ?? 0) + Number(r.amount)));
  return [...m].map(([category, total]) => ({ category, total: r2(total) })).sort((a, b) => b.total - a.total);
}

export interface Insight { type: string; severity: 'info' | 'warning' | 'critical'; message: string; data?: unknown }

@Injectable()
export class AnalyticsService {
  constructor(
    @InjectRepository(Expense) private readonly expenses: Repository<Expense>,
    @InjectRepository(Income) private readonly incomes: Repository<Income>,
    private readonly budgets: BudgetsService,
    private readonly accounts: AccountsService,
  ) {}

  // ponytail: loads rows and aggregates in JS; move to SQL GROUP BY if a user has >100k rows per range.
  private async load(userId: string, { start, end }: Range) {
    const where = { userId, date: Between(new Date(start), new Date(end)) };
    const [expenses, incomes] = await Promise.all([
      this.expenses.find({ where, order: { date: 'DESC', createdAt: 'DESC' } }),
      this.incomes.find({ where, order: { date: 'DESC', createdAt: 'DESC' } }),
    ]);
    return { expenses, incomes };
  }

  private totals(d: { expenses: Expense[]; incomes: Income[] }) {
    const totalIncome = sum(d.incomes), totalExpenses = sum(d.expenses);
    return { totalIncome, totalExpenses, netBalance: r2(totalIncome - totalExpenses) };
  }

  async dashboard(userId: string, from?: Date, to?: Date) {
    const now = new Date();
    const range = from && to ? { start: iso(from), end: iso(to) } : periodRange('monthly', now);
    const d = await this.load(userId, range);
    const [y, m] = range.end.split('-').map(Number);
    const recentTransactions = [
      ...d.incomes.map((i) => ({ type: 'income' as const, id: i.id, amount: i.amount, category: i.category, description: i.description, date: i.date, createdAt: i.createdAt })),
      ...d.expenses.map((e) => ({ type: 'expense' as const, id: e.id, amount: e.amount, category: e.category, description: e.description, date: e.date, createdAt: e.createdAt })),
    ]
      .sort((a, b) => String(b.date).localeCompare(String(a.date)) || +b.createdAt - +a.createdAt)
      .slice(0, 10);
    return {
      range,
      ...this.totals(d),
      recentTransactions,
      spendingByCategory: byCategory(d.expenses),
      budgetUsage: await this.budgets.findAll(userId, { month: m, year: y }),
      accounts: await this.accounts.list(userId), // all-time balances; transfers never enter the income/expense totals above
    };
  }

  async report(userId: string, period: Period, date: Date = new Date()) {
    const range = periodRange(period, date);
    const prevRange = periodRange(period, date, -1);
    const [cur, prev] = await Promise.all([this.load(userId, range), this.load(userId, prevRange)]);
    const t = this.totals(cur), pt = this.totals(prev);
    // yearly → one bucket per month, everything else → one per day
    const keyLen = period === 'yearly' ? 7 : 10;
    const buckets: Record<string, { income: number; expenses: number }> = {};
    const add = (rows: { date: Date; amount: number }[], k: 'income' | 'expenses') =>
      rows.forEach((r) => {
        const b = (buckets[String(r.date).slice(0, keyLen)] ??= { income: 0, expenses: 0 });
        b[k] = r2(b[k] + Number(r.amount));
      });
    add(cur.incomes, 'income');
    add(cur.expenses, 'expenses');
    return {
      period,
      range,
      ...t,
      expensesByCategory: byCategory(cur.expenses),
      incomeByCategory: byCategory(cur.incomes),
      series: Object.entries(buckets).sort().map(([key, v]) => ({ key, ...v })),
      previous: {
        range: prevRange,
        ...pt,
        change: {
          income: pct(t.totalIncome, pt.totalIncome),
          expenses: pct(t.totalExpenses, pt.totalExpenses),
          netBalance: r2(t.netBalance - pt.netBalance),
        },
      },
    };
  }

  /** Budget over/near-limit alerts for one month (>=100% critical, >=80% warning). */
  async budgetAlerts(userId: string, year: number, month: number): Promise<Insight[]> {
    const list = await this.budgets.findAll(userId, { year, month });
    return list
      .filter((b) => b.percentUsed >= 80)
      .map((b) => {
        const name = b.category ?? 'overall';
        const over = b.percentUsed >= 100;
        return {
          type: over ? 'budget_exceeded' : 'budget_near_limit',
          severity: over ? 'critical' : 'warning',
          message: over
            ? `You are over your ${name} budget by ${r2(-b.remaining)}.`
            : `You have used ${b.percentUsed}% of your ${name} budget.`,
          data: { budgetId: b.id, category: b.category, percentUsed: b.percentUsed },
        } as Insight;
      });
  }

  async insights(userId: string): Promise<Insight[]> {
    const now = new Date();
    const range = periodRange('monthly', now);
    const [cur, prev] = await Promise.all([this.load(userId, range), this.load(userId, periodRange('monthly', now, -1))]);
    const out: Insight[] = [];
    const cats = byCategory(cur.expenses);
    if (cats.length) {
      out.push({ type: 'top_category', severity: 'info', message: `Your highest spending category this month is ${cats[0].category} (${cats[0].total}).`, data: cats[0] });
    }
    const spent = sum(cur.expenses), prevSpent = sum(prev.expenses);
    const change = pct(spent, prevSpent);
    if (change !== null) {
      out.push({ type: 'month_over_month', severity: change > 0 ? 'warning' : 'info', message: `Spending is ${Math.abs(change)}% ${change >= 0 ? 'higher' : 'lower'} than last month.`, data: { change, spent, prevSpent } });
    }
    const days = now.getUTCDate();
    if (spent > 0) {
      out.push({ type: 'average_daily_spending', severity: 'info', message: `You spend ${r2(spent / days)} per day on average this month.`, data: { average: r2(spent / days) } });
    }
    return [...out, ...(await this.budgetAlerts(userId, now.getUTCFullYear(), now.getUTCMonth() + 1))];
  }

  /** Income / expense / net totals for a range, e.g. for a summary reminder. */
  async rangeTotals(userId: string, range: Range) {
    return this.totals(await this.load(userId, range));
  }

  /** Legacy shape used by the mobile app: GET /analytics/monthly-summary. */
  async monthlySummary(userId: string, year: number, month: number) {
    const [budgets, { expenses }] = await Promise.all([
      this.budgets.findAll(userId, { year, month }),
      this.load(userId, monthRange(year, month)),
    ]);
    const spentBy = new Map(byCategory(expenses).map((c) => [c.category, c.total]));
    const names = new Set([...spentBy.keys(), ...budgets.map((b) => b.category).filter(Boolean)] as string[]);
    const byCat: Record<string, unknown> = {};
    names.forEach((c) => {
      const spent = spentBy.get(c) ?? 0;
      const budget = budgets.find((b) => b.category === c)?.amount ?? 0;
      byCat[c] = { spent, budget, remaining: r2(budget - spent), percentage: budget > 0 ? r2((spent / budget) * 100) : 0 };
    });
    const totalSpent = sum(expenses);
    const totalBudget = r2(budgets.filter((b) => !b.category).reduce((t, b) => t + b.amount, 0) || budgets.reduce((t, b) => t + b.amount, 0));
    return { totalSpent, totalBudget, remaining: r2(totalBudget - totalSpent), percentage: totalBudget > 0 ? r2((totalSpent / totalBudget) * 100) : 0, byCategory: byCat };
  }
}
