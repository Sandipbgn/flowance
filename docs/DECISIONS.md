# Flowance decision log

Every decision, including small ones: options compared, choice, why. Newest phase last.
Format: **Decision** / Options / Why / Revisit when.

Build order (fixed by the owner): 1) finish features, 2) security audit + fixes, 3) offline-first sync. Commit after each step.

---
## Phase 1 — Feature completion

### D1. Accounts and transfers
Need: move money between accounts (cash, bank, wallet, card).
- A. Transfer = two linked rows (an expense and an income) with a pair id. Reuses existing tables. But it inflates income/expense totals, budgets and insights unless every query filters pairs out; easy to forget; deleting one half corrupts data.
- B. **Chosen: separate `accounts` and `transfers` tables.** Transfers never count as income/expense. Balances are computed, never stored: `opening + income − expense + transfersIn − transfersOut` per account.
- C. Store a running balance column per account. Fast, but drifts on edits/deletes/sync conflicts.
Why B: correctness of totals is the whole product; computed balance can't drift and stays right after offline sync. Cost: one SUM query per account, fine at personal-finance volumes.
Expenses and income get a nullable `accountId`. Null = "no account" (all old data keeps working). A user's first account is created on demand; no forced migration.
Account fields: id, name (≤40, unique per user, case-insensitive), type (cash|bank|wallet|card|other), openingBalance (≥0, 2dp), archived. Archive instead of delete when it has history. Same currency as the user currency.
Revisit when: per-account currencies are needed.

### D2. Currency
- A. Per-transaction currency with FX rates. Needs a rate source, historical rates, conversion everywhere. Large, error-prone.
- B. **Chosen: one display currency per user, chosen from a built-in list (code, symbol, decimals, name), no conversion.** Already stored as `preferences.currency`; server validates against the list; app formats with the symbol/decimals; changing it opens a sheet: relabel only, or convert at a user-typed rate with preview and 24 h undo (see decisions/phase4-currency.md). Amended 2026-12-24: the convert sheet *suggests* a live rate fetched from a public key-less source (D8 exception); no rates are stored with the data.
- C. Free-text currency symbol. No validation, inconsistent formats.
Why B: delivers "custom currency" with no external dependency. Revisit when: users track foreign-currency accounts.

### D3. Profile completion
Fields: first/last name, email (read-only), phone (optional), avatar = initials + colour (no image upload).
- Photo upload needs storage, size/type validation, image scanning, CDN: security surface and cost for little value now. Chosen: initials avatar. Revisit with object storage.

### D4. Insights completion
Compute on the server where the data is complete and on the device when offline. Add: income vs expense per period, previous-period delta, category breakdown, daily trend, savings rate, per-account balances, quarter view skipped (week/month/year cover it).

### D5. API contract (accounts/transfers), shared by server and mobile work
```
GET    /accounts                      -> [{id,name,type,openingBalance,balance,archived}]
POST   /accounts                      {name,type,openingBalance?}  -> account
PUT    /accounts/:id                  {name?,type?,openingBalance?,archived?}
DELETE /accounts/:id                  409 if it has transactions/transfers (archive instead)
GET    /transfers?from&to&accountId   -> [{id,fromAccountId,toAccountId,amount,date,note}]
POST   /transfers                     {fromAccountId,toAccountId,amount,date,note?}  (from != to)
PUT    /transfers/:id   DELETE /transfers/:id
expenses/income create+update accept optional accountId; responses include it.
GET    /meta/currencies               -> [{code,symbol,decimals,name}]
PUT    /users/profile                 {firstName?,lastName?,phone?}
```

---
## Phase 2 — Security audit (details per area in docs/decisions/phase2-*.md)

### D6. Idempotency
Need: a retried request (flaky network, double tap, later the offline outbox) must never create a duplicate or move money twice.
- A. **Chosen: `Idempotency-Key` header (client UUID) on every state-changing POST, stored in Postgres** with user id, method+path, SHA-256 of body, status, response, expiry 24h. Same key + same request → replay stored response; same key + different request → 422; same key still running → 409. Scoped per user.
- B. Client-generated entity ids + upsert only. Free for expenses/income/budgets (already used by the app) but does not cover transfers, account creation, password change, etc. Kept as a second layer, not the only one.
- C. No idempotency. Duplicates on every retry. Rejected.
- Store: Postgres table, not Redis — no new infrastructure to run or secure; volume is tiny; a daily purge removes expired rows.

### D7. Rate limiting and brute force
- Today: in-memory throttler, per IP. Problem 1: behind Caddy every request has the proxy's IP unless `trust proxy` is set → all users share one bucket or the limit is bypassable via X-Forwarded-For. Problem 2: authenticated routes are limited by IP, not user.
- Chosen: set `trust proxy` to the single proxy hop only; authenticated routes keyed by user id, anonymous by IP; login additionally limited per (email, IP) with progressive delay. Storage stays in-memory (single container); Redis is the upgrade path if we ever run >1 instance. Alternatives: Redis store (new infra now, no benefit with 1 instance); hard account lockout (lets an attacker lock out any victim → rejected in favour of throttling).

### D8. Mobile transport/storage hardening
- Certificate pinning: needs a stable domain/cert; none exists yet → deferred (documented), HTTPS-only in release is enforced instead.
- Public rate fetch (exception to "only talks to our API"): `SecureHttp.getPublicJson` may GET public JSON from an allow-list of two exchange-rate hosts only, https always, no auth/cookies, no redirects, 8 s, 512 KB; sends nothing but two currency codes (phase4-currency.md).
- Root/jailbreak detection: easily bypassed, annoys legit users → not done.
- Screen privacy (hide content in app switcher, block screenshots when app lock is on) → done.

---
## Phase 3 — Offline-first sync
Design: `docs/OFFLINE_FIRST.md` (D9–D16). Server implementation decisions (rev stamping, mutation audit, backfill, pull snapshot, reset horizon, push semantics, goals): `docs/decisions/phase3-server-sync.md`.
