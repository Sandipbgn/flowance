# Offline-first architecture

Goal: every action works with no connection (add/edit/delete transactions, transfers, accounts, budgets, goals, categories), is stored on the phone first, and reaches the server automatically when the connection returns, on every device, without duplicates or lost edits.

## Principles
1. **The local database is what the UI reads and writes.** Screens never wait for the network and never call the API for data.
2. **Every local write is also an outbox entry, in one SQLite transaction.** No write can exist without its sync record, or the reverse.
3. **Sync is a background job:** push the outbox, then pull changes. Single-flight, retried with backoff, safe to kill at any moment.
4. **Every operation is idempotent** (client op id + client-generated entity id), so retry is always safe.

## Decisions (options compared)

### D9. Sync protocol
- A. Replay each outbox item against the existing REST endpoints. Reuses code, but N requests, no batch/atomicity, and no way to ask "what changed since X" → pulling needs a new endpoint anyway.
- B. **Chosen: two endpoints, batch push + cursor pull** (`/sync/push`, `/sync/pull`), validated by the same DTO rules as REST. Few round trips, single place for conflict/idempotency logic, pull is the same call for first sync and incremental.
- C. CRDT / operational transform. Right for concurrent collaborative text; heavy and unnecessary for one person's finance rows.
- D. Event sourcing. Elegant audit trail but rewrites the whole backend. Rejected.
- E. GraphQL subscriptions/realtime push. Needs persistent connections; polling on resume + after writes is enough. Revisit with FCM (push can just say "pull now").

### D10. Change cursor
- A. `updatedAt` timestamp as cursor. Breaks when a slow transaction commits after a faster one with a later timestamp (reader skips the row forever) and under clock skew.
- B. Global Postgres sequence. Same commit-order gap as A.
- C. **Chosen: per-user monotonic revision counter.** A row `user_sync(userId, rev)` is incremented inside the same transaction as the write (`UPDATE … SET rev = rev+1 RETURNING rev`); this locks the row, so a user's writes commit in rev order and a reader at cursor N has seen everything ≤ N. Each synced row stores the `rev` of its last write. Cost: writes of one user serialise — irrelevant at personal-finance volume.

### D11. Deletes
- A. Soft-delete column (`deletedAt`) on every table. Every existing query (analytics, balances, lists) must remember to filter it; one miss = deleted money counted.
- B. **Chosen: hard delete + `sync_tombstones(userId, entity, entityId, rev)` table.** Existing queries stay untouched and correct. Pull merges live rows (rev > cursor) with tombstones (rev > cursor). Tombstones purged after 90 days; a client whose cursor is older than the purge horizon gets `resetRequired` and does a full resync.
Implementation: a TypeORM EntitySubscriber stamps `rev` on insert/update and writes the tombstone on remove, inside the caller's transaction, so no service needs to change. Bulk query-builder updates bypass subscribers and must be audited (listed in the server decision file).

### D12. Conflicts
Single user, few devices, rarely the same record edited twice offline.
- A. Field-level merge. Needs per-field versions; complexity for a rare case.
- B. **Chosen: record-level last-writer-wins by arrival order at the server** (arrival order, not client clock, because clocks lie). The push response returns the winning record so the loser converges. Delete vs edit: delete wins (tombstone stays; the client drops its edit). Ops that violate rules (unknown account, duplicate name, archived-with-history) are `rejected` with a code, never silently merged.
- C. Manual conflict UI for everything. Too heavy; only *rejected* ops surface to the user ("Needs attention").

### D13. Client identity of records
Client generates UUID v4 for every new record; the server accepts it (validated, must not already belong to another user → rejected). This makes create idempotent without a server round trip and lets the user keep working on a record before it ever syncs.

### D14. Outbox design (client)
- Table `outbox(seq PK AUTOINCREMENT, opId, entity, entityId, op, payload, attempts, status pending|failed, lastError, createdAt)`; `sync_state(key,value)` holds the cursor.
- **Coalescing** before push: create+update → one create; create+delete → nothing; update+update → last; update+delete → delete.
- FIFO order so parents (accounts) go before children (transactions).
- Poison op (permanent 4xx/`rejected`) → status `failed`, queue keeps flowing; UI lists them with Retry / Edit / Discard. Network/5xx/429 → retry with exponential backoff + jitter, honour Retry-After.
- Pull never overwrites a row that has a pending outbox op (local intent wins until pushed; the push response then supplies the server version).
- Triggers: app start, resume, connectivity regained, 2 s after a local write (debounced), 15 min while foreground, pull-to-refresh. One sync at a time.
- First login on a new device pulls from rev 0 in pages of 500 behind a one-time "Setting up your data" screen; afterwards it is invisible.
- Logout/account switch wipes DB + outbox + cursor (outbox of user A is never pushed with user B's token).
- Connectivity library only *hints* when to try; success/failure of the real request is the source of truth (captive portals report "online").

### D15. Server-only data
Notifications and insights: read from the server when online, last copy cached; insights/dashboard are computed from local data so they work offline. Preferences: local first, `PUT` when online (LWW). System default categories ship in the app.

### D16. UI contract
A sync chip on Home/Activity header: `Synced`, `Syncing…`, `Offline · 3 waiting`, `2 need attention`. Never a blocking spinner or error toast for being offline. "Needs attention" screen under Settings → Sync.

## Wire contract
```
GET  /sync/pull?since=<rev int>&limit=<1..500, default 500>
  -> { rev, hasMore, resetRequired, changes: [ {entity, id, rev, deleted:false, data} | {entity, id, rev, deleted:true} ] }   // ascending rev
POST /sync/push   { ops: [ {opId:uuid, entity, op:'upsert'|'delete', id:uuid, data?} ] }   // <=100 ops, in order
  -> { rev, results: [ {opId, status:'applied'|'duplicate'|'rejected', rev?, record?, error?:{code,message}} ] }
entities: expense, income, transfer, account, budget, goal, category, paymentMethod
```
Each op runs in its own transaction; one rejection does not abort the rest. `duplicate` = opId already applied (returns the original result). Rate limit is per user and sized for batches.
