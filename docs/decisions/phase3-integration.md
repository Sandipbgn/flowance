# Phase 3 — Client ↔ real server integration check

The sync engine was built against `FakeSyncServer`; the server was built in parallel. This file lists every mismatch found by running the real engine + repositories against the real NestJS server, and the fix.
Test: `mobile/test/integration/sync_real_server_test.dart` (skipped unless `FLOWANCE_IT_URL` is set):
`FLOWANCE_IT_URL=http://localhost:3911 fvm flutter test test/integration/sync_real_server_test.dart`.
It registers a throwaway user over HTTP, uses the real `AuthService`/`ApiClient`/`SyncEngine`, three devices = three sqlite files, and checks the result through REST GETs.
Covered: all 8 entities offline→server, second device pull (rows + account balances equal), edit-vs-delete convergence, lost push response replayed as `duplicate`, 620 changes (batched push, paged pull), rejected op (`NAME_TAKEN`) in failedOps with the queue continuing + discard, category/payment-method create and delete, `resetRequired` on a cursor ahead of the server, update/full-replace with nulls, account archive.

| # | Mismatch | Where fixed | Fix |
|---|---|---|---|
| 1 | Client account `data` contains `archived`; server upsert validates with `CreateAccountDto` (whitelist + forbidNonWhitelisted) → every account create was rejected `VALIDATION: property archived should not exist` (and so everything referencing the account: `UNKNOWN_ACCOUNT`). | server | `SyncAccountDto extends CreateAccountDto` (+ optional `archived`) used as the account `Create` class in `sync.service.ts`. REST DTOs unchanged. e2e test added. |
| 2 | Server lower-cases category / payment-method names (`'Pets'` → `'pets'`) and `assertCategory`/`assertMethod` match exactly; the client kept the typed case, so an expense/income/budget using the new custom category (or method) was rejected `Unknown expense category "Pets"`. | client | `LocalCategoryRepository` / `LocalPaymentMethodRepository` trim **and lower-case** the name (dedup compares the same form). Rows created before this fix with capitals are not migrated (pre-release). |
| 3 | Money as binary floats: `0.1 + 0.2` (goal contribute), `1 + i/100` … are sent as `0.30000000000000004`; the server allows max 2 decimals → `VALIDATION`. | client | `entity_specs.dart` `_m()` rounds every amount in `toData` (expense/income/transfer amount, account openingBalance, budget amount, goal target/current) to 2 decimals. |
| 4 | UI text for the new `ID_TAKEN` code was missing (the fake used `GONE`; the real code for "deleted elsewhere" is `DELETED`, which the UI already maps). | client | `sync_screen.dart` `failureReason` maps `ID_TAKEN`. `LIMIT_REACHED` shows the server's own message ("At most 50 accounts"). |

## Checked, no change needed
- Push answers 200 (client accepts any 2xx); results/`record`/`rev` shapes match; `duplicate` clears the outbox.
- Date formats: client sends `yyyy-mm-dd` for expense/income/transfer, ISO datetime for goal `targetDate` (server `IsoDate` normalises to a day); pulled `data` dates parse fine. Extra pulled fields (`userId`, `rev`, timestamps) are ignored by `fromData`.
- Enum values: account types `cash|bank|wallet|card|other` equal on both sides; budget `{amount,category,month,year}` matches; income uses `receivingMethod`, expense `paymentMethod`; tags is a string on both.
- Edit vs delete: push of the edit is rejected `DELETED`, the following pull applies the tombstone and the client drops the failed op, so the user sees nothing to fix.
- `resetRequired` (cursor > server counter) → `rev:0`, no changes → client wipes synced rows, re-pulls from 0.
- Server list endpoints default to 50 (max 100) — the client never reads data over REST, only the test does.
- Throttle: dev default is 60/min per sync route; the test server was started with `THROTTLE_LIMIT=100000` (the 620-op push is 7 requests, well under it).

## Test environment note
The full server e2e suite is green on a fresh database; re-running it many times against the same database showed unrelated flaky failures (socket hang up in other specs), not seen on a fresh DB.

## Production deploy notes (2026-12-24, server 2, /opt/flowance)

- Backup first: `pg_dump -Fc` and a copy of the code dir on the host (kept in /home/ubuntu).
- One deploy with `DB_SYNC=true` to create the new tables/columns, then back to `false`; SchemaGuard then boots cleanly on the existing schema.
- Dockerfile bug found only by really building the image: `RUN mkdir /data/uploads` sat after `USER node`; moved before it.
- No reverse proxy fronts :3200 (bound to 127.0.0.1, reached by SSH tunnel), so `TRUST_PROXY_HOPS=0` in the host .env; compose now passes it through (default 1 for a Caddy-in-front setup).
- Hardened compose (read-only root fs, cap_drop) runs both containers healthy; `ENABLE_SWAGGER=true` was left as the owner had it.
- Smoke test on the live stack: register, sync push (account + expense), pull, 401 without a token. Test user deleted afterwards.
- Everyone has to log in again (old tokens are rejected by design).
