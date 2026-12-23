import { Injectable } from '@nestjs/common';
import { DataSource, EntitySubscriberInterface, InsertEvent, RemoveEvent, UpdateEvent } from 'typeorm';
import { nameOf, nextRev } from './sync.entities-map';

/**
 * D10/D11: stamps `rev` on insert/update and writes the tombstone on remove, inside the caller's transaction
 * (event.manager). Rows without a user (default categories / payment methods) are not synced.
 * Bypassed by repo.delete/update and query builders: see docs/decisions/phase3-server-sync.md SS2.
 */
@Injectable()
export class RevSubscriber implements EntitySubscriberInterface {
  constructor(ds: DataSource) {
    ds.subscribers.push(this);
  }

  async beforeInsert(e: InsertEvent<any>) {
    if (!nameOf(e.metadata.target) || !e.entity?.userId) return;
    e.entity.rev = await nextRev(e.manager, e.entity.userId);
  }

  async beforeUpdate(e: UpdateEvent<any>) {
    const userId = e.entity?.userId ?? e.databaseEntity?.userId;
    if (!e.entity || !nameOf(e.metadata.target) || !userId) return;
    e.entity.rev = await nextRev(e.manager, userId);
  }

  async beforeRemove(e: RemoveEvent<any>) {
    const name = nameOf(e.metadata.target);
    const userId = e.entity?.userId ?? e.databaseEntity?.userId;
    const id = e.entityId ?? e.entity?.id;
    if (!name || !userId || !id) return;
    const rev = await nextRev(e.manager, userId);
    await e.manager.query(
      `INSERT INTO sync_tombstones ("userId", entity, "entityId", rev) VALUES ($1, $2, $3, $4)
       ON CONFLICT ("userId", entity, "entityId") DO UPDATE SET rev = EXCLUDED.rev, "createdAt" = now()`,
      [userId, name, id, rev],
    );
  }
}
