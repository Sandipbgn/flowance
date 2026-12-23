# Phase 3 — Mobile data layer decisions (beyond OFFLINE_FIRST.md D9–D16)

Format: options / chosen / why.

## P1. Where coalescing runs
- A. Over the whole queue right before each push (as D14 reads). Rewrites rows that may already be in flight.
- B. **Chosen: at append time, inside the repository's transaction, against the latest op of the same row** (`coalesce(prev, next)` in `outbox.dart`, pure). Same result as A for D14's four rules, keeps the queue (and the "N waiting" chip) short, no extra pass.
- **Frozen ops:** a pending op with `attempts > 0` may already have been applied by the server (app killed mid-request). It is never modified or merged into: a later edit is appended as a separate op. `attempts` is persisted *before* the request is sent. A `failed` (rejected) op was never applied, so an edit/delete merges into it and resets it to pending (this is the "Edit" in Needs attention).
- Op kinds stored locally: `create | update | delete` (wire: `upsert | delete`); the kind is what makes create+delete → nothing possible.
- Known limit: create+update keeps the create's queue position. If the update points a pre-existing row at a parent created *after* it, the op is rejected (`UNKNOWN_ACCOUNT`) and Retry fixes it.

## P2. Local delete
- A. Keep `deleted=1` rows. Every query must filter. Rejected (same reasoning as D11).
- B. **Chosen: hard-delete the row and append a `delete` op in one transaction.** Pull skips ids that have any outbox op, so a stale server copy cannot resurrect a pending delete.

## P3. Outbox payload
Full record snapshot (`data` shape of the wire contract, no id), not a diff. LWW is record-level (D12), a snapshot makes update+update a plain "keep the last", and lets a dropped create be rebuilt.

## P4. Applying push/pull results
- `applied` with `record`: written only if no *other* outbox op exists for that row (otherwise a newer local edit would be overwritten; its own push brings the server version).
- Pull: row with any outbox op (pending or failed) is skipped. **Tombstone always wins** (D12): local row removed and its outbox ops dropped (the edit is discarded). Unknown `entity` values and records the client cannot represent (overall/custom-period budgets) are ignored, not errors.
- Cursor: advanced inside the same transaction as the page. It becomes the largest `rev` in the page; on the final page it is also raised to the response `rev`. A page that does not advance the cursor ends the loop (no infinite spin on a misbehaving server).
- `resetRequired`: delete synced rows **except rows that have an outbox op** (so an unpushed create survives), cursor=0, pull again. A second `resetRequired` in the same run is treated as a server error.

## P5. Discard / revert
Discard of a failed `create`: remove the op(s) and the local row. Discard of a failed `update`/`delete`: remove the op(s), set cursor back to 0 and sync (the contract has no get-by-id; a full pull is rare, cheap for personal data, and exact because pull skips rows that still have ops).

## P6. Transient failure handling
`ApiClient` already retries once. Engine: network error / 5xx / 429 / timeout → state `offline`, auto triggers suppressed until `backoff = min(15 min, 5 s·2^n) ± 25 % jitter` (or `Retry-After` if larger) and a retry timer is set. Resume, connectivity regained and `syncNow()` clear the backoff. 401 that survives ApiClient's refresh → state `paused`, outbox kept; the next trigger retries (a revoked session ends via AuthService → logout → wipe). A whole-batch 4xx (not 401/429) marks only the first op of the batch `failed` (`HTTP_<status>`) so the queue cannot spin. `ApiException` gained an optional `retryAfter` (additive edit in secure_http/api_client).

## P7. Logout during sync
A generation counter bumps on `stop()` and every guard also checks `isAuthenticated`, before each DB write and again inside each transaction. `AuthService.logout` clears the token *before* the wipe, so an in-flight sync aborts without touching the (re)opened DB of the next user. Wipe itself is unchanged (`wipeLocalData` deletes the DB file → outbox + cursor go with it).

## P8. Local balances
Accounts store `openingBalance`; the balance is computed locally by SQL (opening + income − expenses + transfers in − out) so it works offline. The server's `balance` is ignored.

## P9. Generic entity specs
One `EntitySpec` per entity (table, row↔wire-data mapping) drives migration, pull apply, push apply and repos' outbox appends; typed repositories are thin. Avoids eight copies of the same transaction code.

## P10. Migration v5
New tables created; for old tables: `synced=0, deleted=0` rows → outbox `update`; `deleted=1` rows → outbox `delete` and the row is removed. Old columns stay unused. Cursor is empty after upgrade, so existing users do one full pull (`initialSyncDone` false; the UI should only show the blocking "Setting up" screen when the local DB is also empty).
