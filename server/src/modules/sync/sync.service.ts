import { ConflictException, HttpException, Injectable } from '@nestjs/common';
import { instanceToPlain, plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { DataSource, EntityManager, MoreThan, QueryFailedError } from 'typeorm';
import { AccountsService } from '../accounts/accounts.service';
import { SyncAccountDto, UpdateAccountDto } from '../accounts/dto/account.dto';
import { Account } from '../accounts/entities/account.entity';
import { AttachmentsService } from '../attachments/attachments.service';
import { CreateAttachmentDto } from '../attachments/dto/attachment.dto';
import { Attachment } from '../attachments/entities/attachment.entity';
import { CreateBudgetDto, UpdateBudgetDto } from '../budgets/dto/budget.dto';
import { Budget } from '../budgets/entities/budget.entity';
import { BudgetsService } from '../budgets/budgets.service';
import { CatalogService } from '../catalog/catalog.service';
import { CreateCategoryDto, CreatePaymentMethodDto, UpdateCategoryDto } from '../catalog/dto/catalog.dto';
import { Category } from '../catalog/entities/category.entity';
import { PaymentMethod } from '../catalog/entities/payment-method.entity';
import { CreateExpenseDto, UpdateExpenseDto } from '../expenses/dto/expense.dto';
import { Expense } from '../expenses/entities/expense.entity';
import { ExpensesService } from '../expenses/expenses.service';
import { CreateGoalDto, UpdateGoalDto } from '../goals/dto/goal.dto';
import { SavingGoal } from '../goals/entities/saving-goal.entity';
import { GoalsService } from '../goals/goals.service';
import { CreateIncomeDto, UpdateIncomeDto } from '../income/dto/income.dto';
import { Income } from '../income/entities/income.entity';
import { IncomeService } from '../income/income.service';
import { CreateTransferDto, UpdateTransferDto } from '../transfers/dto/transfer.dto';
import { Transfer } from '../transfers/entities/transfer.entity';
import { TransfersService } from '../transfers/transfers.service';
import { coded } from '../../common/coded-exception';
import { PushOpDto } from './sync.dto';
import { ENTITY_NAMES, SyncEntity, TARGETS } from './sync.entities-map';

type Cls = new () => object;
type Handler = {
  Create: Cls;
  Update?: Cls; // none = immutable (payment methods): an upsert of an existing row changes nothing
  create(userId: string, dto: any): Promise<any>;
  update?(userId: string, id: string, dto: any): Promise<any>;
  remove(userId: string, id: string): Promise<void>;
};
export type OpResult = {
  opId: string;
  status: 'applied' | 'duplicate' | 'rejected';
  rev?: number;
  record?: Record<string, unknown>;
  error?: { code: string; message: string };
};

const json = <T>(v: T): Record<string, unknown> => JSON.parse(JSON.stringify(instanceToPlain(v)));
const rejected = (opId: string, code: string, message: string): OpResult => ({ opId, status: 'rejected', error: { code, message } });

/** Same DTO rules as the REST ValidationPipe: whitelist + forbidNonWhitelisted, no echo of values. Returns the transformed instance or the messages. */
async function parse(Cls: Cls, data: unknown): Promise<{ value: any } | { error: string }> {
  const value = plainToInstance(Cls, data);
  const errs = await validate(value, { whitelist: true, forbidNonWhitelisted: true, validationError: { target: false, value: false } });
  if (!errs.length) return { value };
  return { error: errs.flatMap((e) => Object.values(e.constraints ?? { x: `${e.property} is invalid` })).join('; ') };
}

// Optional nullable columns per entity: null (or absent) in a snapshot clears them.
const CLEARABLE: Partial<Record<SyncEntity, string[]>> = {
  expense: ['paymentMethod', 'note', 'tags', 'accountId'],
  income: ['receivingMethod', 'note', 'tags', 'accountId'],
  transfer: ['note'],
  budget: ['category'],
  goal: ['description', 'iconName'],
};
const PG_RETRY = new Set(['23505', '40P01', '40001']);
const pgCode = (e: unknown) => (e instanceof QueryFailedError ? ((e as any).driverError?.code as string | undefined) : undefined);

@Injectable()
export class SyncService {
  constructor(private readonly ds: DataSource) {}

  // ---------------------------------------------------------------- pull
  async pull(userId: string, since: number, limit: number) {
    // One snapshot for the counter and every table: a row committed between two reads can never be skipped while the cursor moves past it.
    return this.ds.transaction('REPEATABLE READ', async (m) => {
      const [c] = await m.query(`SELECT rev, "purgedRev" FROM user_sync WHERE "userId" = $1`, [userId]);
      const current = Number(c?.rev ?? 0), purged = Number(c?.purgedRev ?? 0);
      // since=0 is a fresh device (nothing stale). A cursor below the purge horizon may have missed deletes; one above the counter is from another server state.
      if (since > 0 && (since < purged || since > current)) return { rev: 0, hasMore: false, resetRequired: true, changes: [] };

      const all: { entity: SyncEntity; id: string; rev: number; deleted: boolean; data?: Record<string, unknown> }[] = [];
      for (const entity of ENTITY_NAMES) {
        const rows = await m.find(TARGETS[entity], { where: { userId, rev: MoreThan(since) }, order: { rev: 'ASC' }, take: limit + 1 });
        for (const r of rows) all.push({ entity, id: r.id, rev: r.rev, deleted: false, data: json(r) });
      }
      const tombs: { entity: SyncEntity; entityId: string; rev: string }[] = await m.query(
        `SELECT entity, "entityId", rev FROM sync_tombstones WHERE "userId" = $1 AND rev > $2 ORDER BY rev LIMIT $3`,
        [userId, since, limit + 1],
      );
      for (const t of tombs) all.push({ entity: t.entity, id: t.entityId, rev: Number(t.rev), deleted: true });

      all.sort((a, b) => a.rev - b.rev);
      const hasMore = all.length > limit;
      const changes = (hasMore ? all.slice(0, limit) : all).map(({ entity, id, rev, deleted, data }) => (deleted ? { entity, id, rev, deleted } : { entity, id, rev, deleted, data }));
      return { rev: hasMore ? changes[changes.length - 1].rev : Math.max(current, changes.at(-1)?.rev ?? 0), hasMore, resetRequired: false, changes };
    });
  }

  // ---------------------------------------------------------------- push
  async push(userId: string, ops: Record<string, unknown>[]) {
    const results: OpResult[] = [];
    for (const raw of ops) results.push(await this.applyOp(userId, raw));
    const [c] = await this.ds.query(`SELECT rev FROM user_sync WHERE "userId" = $1`, [userId]);
    return { rev: Number(c?.rev ?? 0), results };
  }

  private async applyOp(userId: string, raw: Record<string, unknown>): Promise<OpResult> {
    const opId = typeof raw.opId === 'string' ? raw.opId : '';
    const env = await parse(PushOpDto, raw);
    if ('error' in env) return rejected(opId, 'VALIDATION', env.error);
    const op = env.value as PushOpDto;
    for (let attempt = 0; ; attempt++) {
      try {
        return await this.ds.transaction((m) => this.run(m, userId, op));
      } catch (e) {
        if (attempt === 0 && (PG_RETRY.has(pgCode(e) ?? '') || (e as any)?.code === '40P01')) continue; // lost a race with a concurrent writer: redo on a fresh snapshot
        return this.toRejection(op, e);
      }
    }
  }

  private toRejection(op: PushOpDto, e: unknown): OpResult {
    if (e instanceof HttpException) {
      const body = e.getResponse() as any;
      const message = Array.isArray(body?.message) ? body.message.join('; ') : String(body?.message ?? e.message);
      const status = e.getStatus();
      if (status >= 500) throw e;
      return rejected(op.opId, body?.code ?? (status === 409 ? 'CONFLICT' : 'VALIDATION'), message);
    }
    const code = pgCode(e);
    const constraint: string = (e as any)?.driverError?.constraint ?? '';
    if (code === '23505') {
      if (/pkey|^PK_/i.test(constraint)) return rejected(op.opId, 'ID_TAKEN', 'This id is not available');
      return /budget/.test(constraint) ? rejected(op.opId, 'PERIOD_TAKEN', 'A budget for this category and period already exists') : rejected(op.opId, 'NAME_TAKEN', 'Already exists');
    }
    if (code === '23503') {
      return op.op === 'delete' && op.entity === 'account'
        ? rejected(op.opId, 'ACCOUNT_HAS_HISTORY', 'Account has transactions or transfers; archive it instead')
        : rejected(op.opId, 'UNKNOWN_ACCOUNT', 'Unknown account');
    }
    if (code && ['23514', '23502', '22P02', '22007', '22008', '22003', '22001'].includes(code)) return rejected(op.opId, 'VALIDATION', 'Value out of allowed range');
    throw e; // not a business rule: 500, the client retries and already-applied ops answer `duplicate`
  }

  /** Services bound to the op's transaction: REST rules reused as is, every write (row, rev, tombstone) lands in `m`. */
  private handlers(m: EntityManager): Record<SyncEntity, Handler> {
    const catalog = new CatalogService(m.getRepository(Category), m.getRepository(PaymentMethod));
    const accounts = new AccountsService(m.getRepository(Account));
    const expenses = new ExpensesService(m.getRepository(Expense), catalog, accounts);
    const income = new IncomeService(m.getRepository(Income), catalog, accounts);
    const transfers = new TransfersService(m.getRepository(Transfer), accounts);
    const budgets = new BudgetsService(m.getRepository(Budget), m.getRepository(Expense), catalog);
    const goals = new GoalsService(m.getRepository(SavingGoal));
    const attachments = new AttachmentsService(m.getRepository(Attachment));
    return {
      expense: { Create: CreateExpenseDto, Update: UpdateExpenseDto, create: (u, d) => expenses.create(u, d), update: (u, i, d) => expenses.update(u, i, d), remove: (u, i) => expenses.remove(u, i) },
      income: { Create: CreateIncomeDto, Update: UpdateIncomeDto, create: (u, d) => income.create(u, d), update: (u, i, d) => income.update(u, i, d), remove: (u, i) => income.remove(u, i) },
      transfer: { Create: CreateTransferDto, Update: UpdateTransferDto, create: (u, d) => transfers.create(u, d), update: (u, i, d) => transfers.update(u, i, d), remove: (u, i) => transfers.remove(u, i) },
      account: { Create: SyncAccountDto, Update: UpdateAccountDto, create: (u, d) => accounts.create(u, d), update: (u, i, d) => accounts.update(u, i, d), remove: (u, i) => accounts.remove(u, i) },
      budget: { Create: CreateBudgetDto, Update: UpdateBudgetDto, create: (u, d) => budgets.create(u, d), update: (u, i, d) => budgets.update(u, i, d), remove: (u, i) => budgets.remove(u, i) },
      goal: { Create: CreateGoalDto, Update: UpdateGoalDto, create: (u, d) => goals.create(u, d), update: (u, i, d) => goals.update(u, i, d), remove: (u, i) => goals.remove(u, i) },
      category: { Create: CreateCategoryDto, Update: UpdateCategoryDto, create: (u, d) => catalog.createCategory(u, d), update: (u, i, d) => catalog.updateCategory(u, i, d), remove: (u, i) => catalog.deleteCategory(u, i) },
      paymentMethod: { Create: CreatePaymentMethodDto, create: (u, d) => catalog.createMethod(u, d), remove: (u, i) => catalog.deleteMethod(u, i) },
      // Immutable like categories: an upsert of an existing id changes nothing. Bytes travel through POST /attachments/:id.
      attachment: { Create: CreateAttachmentDto, create: (u, d) => attachments.create(u, d), remove: (u, i) => attachments.remove(u, i) },
    };
  }

  private async run(m: EntityManager, userId: string, op: PushOpDto): Promise<OpResult> {
    // duplicate: the op already committed once; answer with what it returned then.
    const [prev] = await m.query(`SELECT result FROM sync_ops WHERE "userId" = $1 AND "opId" = $2`, [userId, op.opId]);
    if (prev) return { ...prev.result, status: 'duplicate' };

    const target = TARGETS[op.entity];
    const h = this.handlers(m)[op.entity];
    const existing = await m.findOne(target, { where: { id: op.id } }); // any user: only to detect a clash, never revealed
    const mine = existing && existing.userId === userId;
    const [tomb] = await m.query(`SELECT rev FROM sync_tombstones WHERE "userId" = $1 AND entity = $2 AND "entityId" = $3`, [userId, op.entity, op.id]);

    let result: OpResult;
    if (op.op === 'delete') {
      if (mine) {
        await h.remove(userId, op.id);
        const [t] = await m.query(`SELECT rev FROM sync_tombstones WHERE "userId" = $1 AND entity = $2 AND "entityId" = $3`, [userId, op.entity, op.id]);
        result = { opId: op.opId, status: 'applied', rev: Number(t.rev) };
      } else {
        result = { opId: op.opId, status: 'applied', ...(tomb ? { rev: Number(tomb.rev) } : {}) }; // absent (or not yours: indistinguishable) = already deleted
      }
    } else {
      if (!op.data || typeof op.data !== 'object' || Array.isArray(op.data)) return rejected(op.opId, 'VALIDATION', 'data must be an object');
      if (existing && !mine) return rejected(op.opId, 'ID_TAKEN', 'This id is not available');
      if (!existing && tomb) return rejected(op.opId, 'DELETED', 'This record was deleted; the delete wins');
      const { id: dataId, ...data } = op.data as Record<string, unknown>;
      if (dataId !== undefined && dataId !== op.id) return rejected(op.opId, 'VALIDATION', 'data.id must equal id');
      if (existing && !h.Update) {
        result = { opId: op.opId, status: 'applied', rev: existing.rev, record: json(existing) };
      } else {
        // The client sends a full snapshot: an upsert of an existing row is a full replace (Create rules, absent/null optional fields clear).
        const p = await parse(h.Create, data);
        if ('error' in p) return rejected(op.opId, 'VALIDATION', p.error);
        delete p.value.id;
        if (existing) for (const k of CLEARABLE[op.entity] ?? []) if (p.value[k] === undefined) p.value[k] = null;
        const saved = existing ? await h.update!(userId, op.id, p.value) : await h.create(userId, Object.assign(p.value, { id: op.id }));
        // Budgets: REST create updates "same category + period" in place under ITS id; here that would hand back another id.
        if (saved?.id !== op.id) throw coded(ConflictException, 'PERIOD_TAKEN', 'A budget for this category and period already exists');
        const row = await m.findOneByOrFail(target, { id: op.id });
        result = { opId: op.opId, status: 'applied', rev: row.rev, record: json(row) };
      }
    }
    await m.query(`INSERT INTO sync_ops ("userId", "opId", result) VALUES ($1, $2, $3)`, [userId, op.opId, JSON.stringify(result)]);
    return result;
  }
}
