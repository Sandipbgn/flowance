import { Injectable, Logger, OnModuleInit } from '@nestjs/common';
import { DataSource } from 'typeorm';

const NIL = `'00000000-0000-0000-0000-000000000000'::uuid`;
const index = (name: string, on: string, unique = false) => `CREATE ${unique ? 'UNIQUE ' : ''}INDEX IF NOT EXISTS ${name} ON ${on}`;
// NOT VALID: enforced for every new/updated row without rescanning legacy rows.
const check = (table: string, name: string, expr: string) =>
  `DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = '${name}') THEN ALTER TABLE ${table} ADD CONSTRAINT ${name} CHECK (${expr}) NOT VALID; END IF; END $$`;

export const SCHEMA_STATEMENTS = [
  index('uq_accounts_user_lname', 'accounts ("userId", lower(name))', true),
  index('uq_categories_user_lname_type', `categories (COALESCE("userId", ${NIL}), lower(name), type)`, true),
  index('uq_payment_methods_user_lname', `payment_methods (COALESCE("userId", ${NIL}), lower(name))`, true),
  index('uq_budgets_user_cat_period', `budgets ("userId", COALESCE(category, ''), "startDate", "endDate")`, true),
  index('ix_expenses_user_date', 'expenses ("userId", date DESC)'),
  index('ix_incomes_user_date', 'incomes ("userId", date DESC)'),
  index('ix_transfers_user_date', 'transfers ("userId", date DESC)'),
  index('ix_expenses_account', 'expenses ("accountId") WHERE "accountId" IS NOT NULL'),
  index('ix_incomes_account', 'incomes ("accountId") WHERE "accountId" IS NOT NULL'),
  index('ix_transfers_from', 'transfers ("fromAccountId")'),
  index('ix_transfers_to', 'transfers ("toAccountId")'),
  index('ix_budgets_user_start', 'budgets ("userId", "startDate")'),
  index('ix_notifications_user_created', 'notifications ("userId", "createdAt" DESC)'),
  check('expenses', 'ck_expenses_amount_pos', 'amount > 0'),
  check('incomes', 'ck_incomes_amount_pos', 'amount > 0'),
  check('transfers', 'ck_transfers_amount_pos', 'amount > 0'),
  check('transfers', 'ck_transfers_distinct', '"fromAccountId" <> "toAccountId"'),
  check('budgets', 'ck_budgets_amount_pos', 'amount > 0'),
  check('budgets', 'ck_budgets_month', 'month BETWEEN 1 AND 12'),
  check('budgets', 'ck_budgets_period', '"endDate" >= "startDate"'),
  check('accounts', 'ck_accounts_opening_nonneg', '"openingBalance" >= 0'),
];

/**
 * Prod runs with DB_SYNC=false, so entity decorators never reach it. These statements are idempotent and run at every
 * start. A failing statement (e.g. legacy duplicates block a unique index, or a table is not created yet) is logged
 * and skipped: the API keeps running, the constraint is simply missing until the data is fixed. See README.
 */
@Injectable()
export class SchemaGuard implements OnModuleInit {
  private readonly log = new Logger('SchemaGuard');
  constructor(private readonly ds: DataSource) {}

  async onModuleInit() {
    for (const sql of SCHEMA_STATEMENTS) {
      try {
        await this.ds.query(sql);
      } catch (e: any) {
        this.log.error(`not applied: ${sql.slice(0, 90)}... -> ${e.message}`);
      }
    }
  }
}
