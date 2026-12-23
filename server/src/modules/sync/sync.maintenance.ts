import { Injectable, Logger, OnApplicationBootstrap } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { DataSource } from 'typeorm';

export const TOMBSTONE_DAYS = 90, OPS_DAYS = 7;
// Table behind each wire entity that has per-user rows to backfill.
const TABLES: [string, string][] = [
  ['expense', 'expenses'], ['income', 'incomes'], ['transfer', 'transfers'], ['account', 'accounts'],
  ['budget', 'budgets'], ['goal', 'saving_goals'], ['category', 'categories'], ['paymentMethod', 'payment_methods'],
];

@Injectable()
export class SyncMaintenance implements OnApplicationBootstrap {
  private readonly log = new Logger('Sync');
  constructor(private readonly ds: DataSource) {}

  /** After every onModuleInit (SchemaGuard has added the rev columns by now). Failure is logged, never stops the API. */
  async onApplicationBootstrap() {
    try {
      await this.backfill();
    } catch (e: any) {
      this.log.error(`backfill failed: ${e.message}`);
    }
  }

  /**
   * Gives rows that still have rev 0 (created before sync existed) a rev, so the first pull returns them.
   * One transaction per user; the counter row is locked first so concurrent writers wait and get higher revs.
   * Idempotent: only rev 0 rows are touched. Raw UPDATE on purpose (updatedAt must not change).
   */
  async backfill(): Promise<number> {
    const pending = TABLES.map(([, t]) => `SELECT "userId" FROM ${t} WHERE rev = 0 AND "userId" IS NOT NULL`).join(' UNION ');
    const users: { userId: string }[] = await this.ds.query(pending);
    for (const { userId } of users) {
      await this.ds.transaction(async (m) => {
        const [{ rev }] = await m.query(
          `INSERT INTO user_sync ("userId", rev) VALUES ($1, 0) ON CONFLICT ("userId") DO UPDATE SET rev = user_sync.rev RETURNING rev`,
          [userId],
        );
        const rows: { t: string; id: string }[] = await m.query(
          TABLES.map(([, t]) => `SELECT '${t}' AS t, id::text, "createdAt" FROM ${t} WHERE "userId" = $1 AND rev = 0`).join(' UNION ALL ') +
            ' ORDER BY "createdAt", id',
          [userId],
        );
        let next = Number(rev);
        const byTable = new Map<string, { ids: string[]; revs: number[] }>();
        for (const r of rows) {
          const b = byTable.get(r.t) ?? { ids: [], revs: [] };
          b.ids.push(r.id);
          b.revs.push(++next);
          byTable.set(r.t, b);
        }
        for (const [t, b] of byTable) {
          await m.query(`UPDATE ${t} x SET rev = v.rev FROM unnest($1::uuid[], $2::bigint[]) AS v(id, rev) WHERE x.id = v.id AND x."userId" = $3`, [b.ids, b.revs, userId]);
        }
        await m.query(`UPDATE user_sync SET rev = $2 WHERE "userId" = $1`, [userId, next]);
      });
    }
    if (users.length) this.log.log(`backfilled rev for ${users.length} user(s)`);
    return users.length;
  }

  /** Daily: tombstones older than 90 days go and the per-user reset horizon moves up to the highest purged rev (one statement). Old op records go too. */
  @Cron('45 3 * * *')
  async purge(now = new Date()) {
    await this.ds.query(
      `WITH d AS (DELETE FROM sync_tombstones WHERE "createdAt" < $1 RETURNING "userId", rev),
            m AS (SELECT "userId", max(rev) AS r FROM d GROUP BY "userId")
       UPDATE user_sync u SET "purgedRev" = GREATEST(u."purgedRev", m.r) FROM m WHERE u."userId" = m."userId"`,
      [new Date(now.getTime() - TOMBSTONE_DAYS * 86400_000)],
    );
    await this.ds.query(`DELETE FROM sync_ops WHERE "createdAt" < $1`, [new Date(now.getTime() - OPS_DAYS * 86400_000)]);
  }
}
