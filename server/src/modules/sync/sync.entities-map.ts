import { EntityTarget } from 'typeorm';
import { Attachment } from '../attachments/entities/attachment.entity';
import { Account } from '../accounts/entities/account.entity';
import { Budget } from '../budgets/entities/budget.entity';
import { Category } from '../catalog/entities/category.entity';
import { PaymentMethod } from '../catalog/entities/payment-method.entity';
import { Expense } from '../expenses/entities/expense.entity';
import { SavingGoal } from '../goals/entities/saving-goal.entity';
import { Income } from '../income/entities/income.entity';
import { Transfer } from '../transfers/entities/transfer.entity';

export const ENTITY_NAMES = ['expense', 'income', 'transfer', 'account', 'budget', 'goal', 'category', 'paymentMethod', 'attachment'] as const;
export type SyncEntity = (typeof ENTITY_NAMES)[number];

/** Wire entity name -> TypeORM class. */
export const TARGETS: Record<SyncEntity, EntityTarget<any> & Function> = {
  expense: Expense,
  income: Income,
  transfer: Transfer,
  account: Account,
  budget: Budget,
  goal: SavingGoal,
  category: Category,
  paymentMethod: PaymentMethod,
  attachment: Attachment,
};

export const nameOf = (target: unknown): SyncEntity | undefined => ENTITY_NAMES.find((n) => TARGETS[n] === target);

/** Next per-user revision. Takes the counter row lock until the surrounding transaction ends. */
export async function nextRev(m: { query(sql: string, params?: unknown[]): Promise<any> }, userId: string): Promise<number> {
  const rows = await m.query(
    `INSERT INTO user_sync ("userId", rev) VALUES ($1, 1)
     ON CONFLICT ("userId") DO UPDATE SET rev = user_sync.rev + 1 RETURNING rev`,
    [userId],
  );
  return Number(rows[0].rev);
}
