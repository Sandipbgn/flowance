import { BadRequestException, ConflictException, Injectable, NotFoundException, OnModuleInit } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { FindOptionsWhere, IsNull, LessThanOrEqual, MoreThanOrEqual, Repository } from 'typeorm';
import { coded } from '../../common/coded-exception';
import { Budget } from './entities/budget.entity';
import { Expense } from '../expenses/entities/expense.entity';
import { BudgetFilterDto, CreateBudgetDto, UpdateBudgetDto } from './dto/budget.dto';
import { CatalogService } from '../catalog/catalog.service';
import { monthRange } from '../../common/period';
import { assertRange } from '../../common/date-range';
import { page } from '../../common/dto/pagination.dto';
import { fromCents, percent, toCents } from '../../common/money';

export type BudgetWithUsage = Budget & { spent: number; remaining: number; percentUsed: number };

@Injectable()
export class BudgetsService implements OnModuleInit {
  constructor(
    @InjectRepository(Budget) private readonly repo: Repository<Budget>,
    @InjectRepository(Expense) private readonly expenses: Repository<Expense>,
    private readonly catalog: CatalogService,
  ) {}

  /** Rows created before custom periods existed have no dates; derive them from month/year. */
  async onModuleInit() {
    await this.repo.query(`UPDATE budgets
      SET "startDate" = make_date(year, month, 1),
          "endDate" = (make_date(year, month, 1) + interval '1 month - 1 day')::date
      WHERE "startDate" IS NULL`);
  }

  /** Normalises dto to {month, year, startDate, endDate}; 400 if neither a month nor a valid range is given. */
  private resolvePeriod(dto: { month?: number; year?: number; startDate?: string; endDate?: string }) {
    if (dto.startDate || dto.endDate) {
      if (!dto.startDate || !dto.endDate) throw new BadRequestException('startDate and endDate go together');
      if (dto.endDate < dto.startDate) throw new BadRequestException('endDate must not be before startDate');
      assertRange(dto.startDate, dto.endDate, 'budget period');
      const [year, month] = dto.startDate.split('-').map(Number);
      return { month, year, startDate: dto.startDate, endDate: dto.endDate };
    }
    if (!dto.month || !dto.year) throw new BadRequestException('Provide month and year, or startDate and endDate');
    const { start, end } = monthRange(dto.year, dto.month);
    return { month: dto.month, year: dto.year, startDate: start, endDate: end };
  }

  /** Adds spent / remaining / percentUsed. One SQL statement for all budgets; sums are Postgres numeric, scoped to the user on both sides of the join. */
  async withUsage(userId: string, budgets: Budget[]): Promise<BudgetWithUsage[]> {
    if (!budgets.length) return [];
    const rows: { id: string; spent: string }[] = await this.repo.query(
      `SELECT b.id, COALESCE(SUM(e.amount), 0)::text AS spent
         FROM budgets b
         LEFT JOIN expenses e ON e."userId" = b."userId" AND e.date BETWEEN b."startDate" AND b."endDate"
                             AND (b.category IS NULL OR e.category = b.category)
        WHERE b."userId" = $1 AND b.id = ANY($2::uuid[])
        GROUP BY b.id`,
      [userId, budgets.map((b) => b.id)],
    );
    const spentBy = new Map(rows.map((r) => [r.id, toCents(r.spent)]));
    return budgets.map((b) => {
      const spent = spentBy.get(b.id) ?? 0;
      return Object.assign(b, { spent: fromCents(spent), remaining: fromCents(toCents(b.amount) - spent), percentUsed: percent(spent, toCents(b.amount)) });
    });
  }

  private async checkCategory(userId: string, category?: string | null) {
    if (category) await this.catalog.assertCategory(userId, 'expense', category);
  }

  async create(userId: string, dto: CreateBudgetDto) {
    await this.checkCategory(userId, dto.category);
    const period = this.resolvePeriod(dto);
    const where = { userId, category: dto.category ?? IsNull(), startDate: period.startDate, endDate: period.endDate };
    if (dto.id) {
      const owner = await this.repo.findOneBy({ id: dto.id });
      if (owner && owner.userId !== userId) throw new ConflictException('ID already in use');
    }
    // Same id, or same category + period: update in place.
    const existing =
      (dto.id ? await this.repo.findOneBy({ id: dto.id, userId }) : null) ??
      (await this.repo.findOne({ where: where as FindOptionsWhere<Budget> }));
    const saved = existing
      ? await this.repo.save(Object.assign(existing, { amount: dto.amount, category: dto.category ?? null, ...period }))
      : await this.repo.save(this.repo.create({ id: dto.id, amount: dto.amount, category: dto.category ?? null, ...period, userId }));
    return (await this.withUsage(userId, [saved]))[0];
  }

  async findAll(userId: string, f: BudgetFilterDto = {}) {
    const where: FindOptionsWhere<Budget> = { userId };
    if (f.category) where.category = f.category;
    if (f.month && f.year) {
      const { start, end } = monthRange(f.year, f.month);
      where.startDate = LessThanOrEqual(end);
      where.endDate = MoreThanOrEqual(start);
    } else if (f.year) {
      where.startDate = LessThanOrEqual(`${f.year}-12-31`);
      where.endDate = MoreThanOrEqual(`${f.year}-01-01`);
    }
    return this.withUsage(userId, await this.repo.find({ where, order: { year: 'DESC', month: 'DESC', createdAt: 'DESC', id: 'ASC' }, ...page(f) }));
  }

  private async get(userId: string, id: string) {
    const b = await this.repo.findOne({ where: { id, userId } });
    if (!b) throw new NotFoundException(`Budget with ID ${id} not found`);
    return b;
  }

  async findOne(userId: string, id: string) {
    return (await this.withUsage(userId, [await this.get(userId, id)]))[0];
  }

  async update(userId: string, id: string, dto: UpdateBudgetDto) {
    const b = await this.get(userId, id);
    await this.checkCategory(userId, dto.category);
    const touchesPeriod = dto.month || dto.year || dto.startDate || dto.endDate;
    const period = touchesPeriod
      ? this.resolvePeriod({ month: dto.month ?? b.month, year: dto.year ?? b.year, startDate: dto.startDate, endDate: dto.endDate })
      : {};
    const next = { category: dto.category !== undefined ? dto.category : b.category, startDate: b.startDate, endDate: b.endDate, ...period };
    const dup = await this.repo.findOne({
      where: { userId, category: next.category ?? IsNull(), startDate: next.startDate, endDate: next.endDate } as FindOptionsWhere<Budget>,
    });
    if (dup && dup.id !== id) throw coded(ConflictException, 'PERIOD_TAKEN', 'A budget for this category and period already exists');
    await this.repo.save(Object.assign(b, { amount: dto.amount ?? b.amount, category: next.category ?? null, ...period }));
    return this.findOne(userId, id);
  }

  async remove(userId: string, id: string) {
    await this.repo.remove(await this.get(userId, id)); // remove (not delete): the sync subscriber writes the tombstone
  }
}
