import { Injectable, Logger } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { promises as fs } from 'fs';
import { join } from 'path';
import { DataSource, EntitySubscriberInterface, RemoveEvent } from 'typeorm';
import { Expense } from '../expenses/entities/expense.entity';
import { Income } from '../income/entities/income.entity';
import { store } from './attachment-file';
import { Attachment } from './entities/attachment.entity';

const UUID = /^[0-9a-f-]{36}$/;
const GRACE_MS = 10 * 60_000;

/**
 * Deleting an expense/income deletes its attachment rows (and so their tombstones) in the same transaction.
 * Files are removed by the sweep below (never inside a transaction that might roll back).
 */
@Injectable()
export class AttachmentCascade implements EntitySubscriberInterface {
  constructor(ds: DataSource) {
    ds.subscribers.push(this);
  }

  async beforeRemove(e: RemoveEvent<any>) {
    const ownerType = e.metadata.target === Expense ? 'expense' : e.metadata.target === Income ? 'income' : null;
    const userId = e.entity?.userId ?? e.databaseEntity?.userId;
    const id = e.entityId ?? e.entity?.id;
    if (!ownerType || !userId || !id) return;
    const rows = await e.manager.find(Attachment, { where: { userId, ownerId: id, ownerType } });
    if (rows.length) await e.manager.remove(rows);
  }
}

@Injectable()
export class AttachmentsMaintenance {
  private readonly log = new Logger('Attachments');
  constructor(private readonly ds: DataSource) {}

  /** Hourly: files with no row (deleted owner, deleted user, aborted upload) and stale temp files go. */
  @Cron('15 * * * *')
  async sweep(now = Date.now(), graceMs = GRACE_MS): Promise<number> {
    let removed = 0;
    let users: string[];
    try {
      users = await fs.readdir(store.root());
    } catch {
      return 0; // nothing uploaded yet
    }
    for (const userId of users.filter((u) => UUID.test(u))) {
      const dir = join(store.root(), userId);
      const keep = new Set((await this.ds.query(`SELECT "storedName" FROM attachments WHERE "userId" = $1`, [userId])).map((r: any) => `${r.storedName}.bin`));
      for (const f of await fs.readdir(dir)) {
        const st = await fs.stat(join(dir, f)).catch(() => null);
        if (!st || keep.has(f) || now - st.mtimeMs < graceMs) continue;
        await fs.rm(join(dir, f), { force: true });
        removed++;
      }
      if (!(await fs.readdir(dir)).length) await fs.rmdir(dir).catch(() => undefined);
    }
    if (removed) this.log.log(`removed ${removed} orphan file(s)`);
    return removed;
  }
}
