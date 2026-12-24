import { Injectable, Logger, OnModuleInit } from '@nestjs/common';
import { DataSource } from 'typeorm';

const NIL = `'00000000-0000-0000-0000-000000000000'::uuid`;
const index = (name: string, on: string, unique = false) => `CREATE ${unique ? 'UNIQUE ' : ''}INDEX IF NOT EXISTS ${name} ON ${on}`;
// NOT VALID: enforced for every new/updated row without rescanning legacy rows.
const check = (table: string, name: string, expr: string) =>
  `DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = '${name}') THEN ALTER TABLE ${table} ADD CONSTRAINT ${name} CHECK (${expr}) NOT VALID; END IF; END $$`;

// D9-D16 sync (phase 3). Tables first, then rev columns, then everything that references them.
const SYNCED_TABLES = ['expenses', 'incomes', 'transfers', 'accounts', 'budgets', 'categories', 'payment_methods'];
const SYNC_DDL = [
  `CREATE TABLE IF NOT EXISTS user_sync ("userId" uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
     rev bigint NOT NULL DEFAULT 0, "purgedRev" bigint NOT NULL DEFAULT 0)`,
  `CREATE TABLE IF NOT EXISTS sync_tombstones ("userId" uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     entity varchar(16) NOT NULL, "entityId" uuid NOT NULL, rev bigint NOT NULL, "createdAt" timestamptz NOT NULL DEFAULT now(),
     PRIMARY KEY ("userId", entity, "entityId"))`,
  `CREATE TABLE IF NOT EXISTS sync_ops ("userId" uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     "opId" uuid NOT NULL, result jsonb NOT NULL, "createdAt" timestamptz NOT NULL DEFAULT now(), PRIMARY KEY ("userId", "opId"))`,
  `CREATE TABLE IF NOT EXISTS saving_goals (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name varchar(40) NOT NULL,
     "targetAmount" numeric(12,2) NOT NULL, "currentAmount" numeric(12,2) NOT NULL DEFAULT 0, "targetDate" date NOT NULL,
     description text, "iconName" varchar(50), "userId" uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     rev bigint NOT NULL DEFAULT 0, "createdAt" timestamp NOT NULL DEFAULT now(), "updatedAt" timestamp NOT NULL DEFAULT now())`,
  // Phase 4 attachments: metadata only, the bytes live under UPLOAD_DIR.
  `CREATE TABLE IF NOT EXISTS attachments (id uuid PRIMARY KEY, "ownerType" varchar(16) NOT NULL, "ownerId" uuid NOT NULL,
     mime varchar(24) NOT NULL, size int NOT NULL, sha256 char(64) NOT NULL, uploaded boolean NOT NULL DEFAULT false,
     "storedName" uuid NOT NULL, "userId" uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
     rev bigint NOT NULL DEFAULT 0, "createdAt" timestamp NOT NULL DEFAULT now())`,
  `CREATE INDEX IF NOT EXISTS ix_attachments_owner ON attachments ("userId", "ownerId")`,
  ...[...SYNCED_TABLES, 'saving_goals', 'attachments'].flatMap((t) => [
    `ALTER TABLE ${t} ADD COLUMN IF NOT EXISTS rev bigint NOT NULL DEFAULT 0`,
    `CREATE INDEX IF NOT EXISTS ix_${t}_user_rev ON ${t} ("userId", rev)`,
  ]),
  `ALTER TABLE categories ADD COLUMN IF NOT EXISTS "sortOrder" integer NOT NULL DEFAULT 0`,
  `CREATE INDEX IF NOT EXISTS ix_sync_tombstones_user_rev ON sync_tombstones ("userId", rev)`,
  `CREATE INDEX IF NOT EXISTS ix_sync_ops_created ON sync_ops ("createdAt")`,
];

export const SCHEMA_STATEMENTS = [
  ...SYNC_DDL,
  index('uq_goals_user_lname', 'saving_goals ("userId", lower(name))', true),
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
  check('saving_goals', 'ck_goals_target_pos', '"targetAmount" > 0'),
  check('attachments', 'ck_attachments_size', 'size BETWEEN 1 AND 5242880'),
  check('attachments', 'ck_attachments_owner_type', `"ownerType" IN ('expense','income')`),
  check('saving_goals', 'ck_goals_current_nonneg', '"currentAmount" >= 0'),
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
