# Phase 3 — Server sync (agent S-C)

Implements D9–D16 of `docs/OFFLINE_FIRST.md` and its wire contract unchanged. Below: only decisions beyond the doc.
Format: options / chosen / why / revisit when.

## SS1. Where `rev` is stamped
- A. Each service stamps rev by hand. 16 write sites, one forgotten = silent data loss for sync.
- B. **Chosen: one TypeORM `EntitySubscriber`** (`rev.subscriber.ts`). `beforeInsert`/`beforeUpdate` take `rev` from `user_sync` via `event.manager` (the caller's transaction), `beforeRemove` stamps and writes the tombstone. A no-op save (no diff) fires no update event, so it does not bump rev.
- Default catalog rows (`userId` null) are skipped: they ship in the app and are never synced.
- Lock order: every writer takes its row lock (if any) first and the `user_sync` row last (the stamp happens inside `save`), so two writers cannot deadlock on (row, counter). Deadlock (40P01) and serialization errors are retried once by push anyway.

## SS2. Audit: writes that bypass subscribers
Grep of `.update(`, `.delete(`, query builder `update/delete/insert`, `.query(` over all of `src`:
| place | action |
|---|---|
| expenses / income / transfers / budgets / accounts `remove` (`repo.delete({id,userId})`) | converted to `findOne` + `repo.remove(entity)` (tombstone via subscriber) |
| catalog `deleteCategory` / `deleteMethod` | same |
| `BudgetsService.onModuleInit` raw `UPDATE budgets SET startDate…` (legacy rows without dates) | left raw: it only touches pre-feature rows that still have rev 0; the boot backfill (runs later, `onApplicationBootstrap`) gives them a rev |
| `SyncBackfill` raw `UPDATE … SET rev` | intentionally raw (assigns revs; must not change `updatedAt`) |
| notifications `insert … orIgnore`, `update readAt`; sessions; users password/session revoke; idempotency; security events | not synced entities → no stamp needed |
| `seed.ts` `users.delete` / account deletion | cascades by FK (tombstones, `user_sync`, `sync_ops`, goals are `ON DELETE CASCADE`); subscribers do not fire and must not |
| analytics, accounts balance, budgets usage | `SELECT` only |
Rule for the future: a write to a synced table must go through `repo.save/remove` (or stamp manually via `nextRev`). A unit-level guard test asserts that REST delete produces a tombstone.

## SS3. Existing rows (rev 0)
- A. Pull treats `rev=0` rows specially. Complicates the cursor.
- B. **Chosen: boot-time backfill** (`SyncBackfill`, `onApplicationBootstrap`, after SchemaGuard). Per user, one transaction: lock the counter row, collect rev-0 rows of all 8 tables ordered by `createdAt,id`, assign consecutive revs, set the counter. Idempotent (only rev 0), safe with concurrent writers (they wait on the counter lock and get higher revs), safe if two instances boot together.
- Tombstones for rows deleted before this feature do not exist; a device that synced via REST cannot have been offline-first before, so nothing is lost.

## SS4. Schema in prod (DB_SYNC=false)
`SchemaGuard` gets `CREATE TABLE IF NOT EXISTS` for `user_sync`, `sync_tombstones`, `sync_ops`, `saving_goals` and `ALTER TABLE … ADD COLUMN IF NOT EXISTS rev bigint NOT NULL DEFAULT 0` + `(userId, rev)` indexes for the 8 synced tables. The README "one-time DB_SYNC=true" is no longer needed for these. Entities exist as well (dev/test use `synchronize`); the DDL is kept in step by hand (same cost as the existing guard statements). No `@Index` decorators on `rev` to avoid duplicate auto-named indexes next to the guard's named ones.

## SS5. Reading a consistent pull
Each entity table is read separately, so with `READ COMMITTED` a row committed between two reads could be skipped while a later read advances the cursor past it. **Chosen: one `REPEATABLE READ` transaction per pull** (single snapshot for all 9 reads and the counter). Because writers hold the counter lock until commit, commit order = rev order, so a snapshot that contains rev N contains everything below N. The e2e test pulls in a loop while 20 writers run and asserts the union is complete.
- Each source is read with `LIMIT limit+1` ordered by rev, merged in memory, cut to `limit`; `hasMore` = more than `limit` candidates. Returned `rev` = last included change when `hasMore`, else the user's current counter (the counter can be ahead of the max row rev because overwritten revs disappear).

## SS6. Reset horizon and `resetRequired`
- A. global "oldest tombstone" value. One user's purge would force resets on everyone.
- B. **Chosen: `user_sync.purgedRev`** = highest rev of any purged tombstone of that user. The purge job deletes tombstones older than 90 days and raises `purgedRev` in one SQL statement.
- `resetRequired` = `since > 0 AND (since < purgedRev OR since > currentRev)`. `since = 0` is a fresh device (nothing stale, never needs a reset, avoids a reset loop). `since > currentRev` = the client is ahead of the server (restored backup/other environment) → resync. Response then: `{rev:0, hasMore:false, resetRequired:true, changes:[]}`.
- `sync_ops` rows are purged after 7 days in the same job.

## SS7. Push semantics
- Each op runs in its own transaction with **tx-bound service instances** (`new ExpensesService(m.getRepository(Expense), …)`): all REST business rules (caps, unique names, period rules, account ownership) are reused with zero duplication, and every write (row, rev, tombstone, `sync_ops` row) commits or rolls back together. Options considered: re-implement per-entity appliers (duplicates rules, drifts), thread an `EntityManager` through every service method (16 signature changes), AsyncLocalStorage (magic). Cost: the service constructors are called by hand in one file (tsc catches signature changes).
- Validation: `plainToInstance(CreateDto | UpdateDto)` + `validate({whitelist, forbidNonWhitelisted})`, same classes as REST. Mobile sends a FULL snapshot (nulls included, no id/timestamps), so **upsert = full replace**: both create and update validate with the Create DTO; for an existing row the optional nullable columns (note, tags, paymentMethod/receivingMethod, accountId, budget category, goal description/iconName) that are null or absent are cleared. The services' `update` is still what writes. `data.id`, if present, must equal `op.id` and is stripped before validating (income/transfer/account DTOs have no `id`).
- Ownership: the id is looked up regardless of user. Another user's id → `rejected ID_TAKEN` on upsert (indistinguishable from a collision), and `applied` on delete (absent from this user's view; nothing happens). Delete of an absent id → `applied`.
- Tombstone present + upsert → `rejected DELETED` (delete wins). Tombstone on a REST re-create with the same id is left alone (pull order by rev keeps it correct).
- Categories and payment methods are immutable (no update endpoint, referenced by name): an upsert of an existing one returns the current record as `applied` without changes.
- `duplicate`: `sync_ops(userId, opId, result)` row is written in the op's transaction **only for applied ops**; rejected ops are not stored so a corrected retry with the same opId works. Replay returns the stored result with `status:'duplicate'`.
- Error codes (contract list + three additions, all documented for the mobile agent): `VALIDATION`, `NAME_TAKEN` (accounts, categories, methods, goals), `PERIOD_TAKEN` (budget for same category+period under another id), `UNKNOWN_ACCOUNT`, `ACCOUNT_HAS_HISTORY`, `ID_TAKEN`, `DELETED`, `LIMIT_REACHED` (per-user caps). Codes travel on the service exceptions (`code` in the exception body; REST responses still show only `message`).
- Unexpected errors (not a business rule) abort the request with 500; ops already committed are in `sync_ops`, so the client's retry gets `duplicate` for them.
- Unique/PK races between two concurrent pushes: 23505 / 40P01 → the op is retried once in a fresh transaction, then mapped (`uq_*` → NAME_TAKEN/PERIOD_TAKEN, PK → ID_TAKEN).
- Push response `rev` = the user's counter after the batch; a result's `rev` = rev of the written record (delete: tombstone rev).

## SS8. `data` shape
`data` is the entity as REST serialises it (`ClassSerializerInterceptor`: numbers as numbers via the column transformers, `date` as `yyyy-mm-dd`, timestamps ISO) including `userId` and `rev`. Derived values are **not** included: account `balance`, budget `spent/remaining/percentUsed` (they depend on other rows, would go stale without bumping the row's rev; the app computes them from local data, D15).

## SS9. Saving goals (new)
Entity `saving_goals` (`id` client uuid, userId, name ≤40, targetAmount >0 ≤1e9 2dp, currentAmount ≥0 ≤1e9 2dp, targetDate ISO date, description ≤1000, iconName ≤50, createdAt, updatedAt, rev). REST `GET/POST/PUT/DELETE /goals`, POST `@Idempotent`, optional client `id` on create, unique `(userId, lower(name))`, cap 100 per user (storage bound, same style as the other caps). The mobile model sends `targetDate` as an ISO datetime; `IsoDate` normalises it to `yyyy-mm-dd`.

## SS10. Limits
- Throttle: `@Throttle` 60/min per user on each sync route (separate bucket per route; user-keyed by the existing guard). `THROTTLE_LIMIT` still overrides (tests).
- Body: `/sync/push` gets a 512 kb JSON parser **only when an `Authorization` header is present** (so anonymous callers keep the 100 kb limit); everything else stays 100 kb. Configured in `main.ts` (e2e tests use their own pipeline; size is not asserted there).
- Pull `limit` 1..500 (default 500), `since` integer ≥ 0.
