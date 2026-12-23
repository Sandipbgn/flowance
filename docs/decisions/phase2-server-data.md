# Phase 2 — Server data/API/infra audit (agent S-B)

Scope: expenses, income, budgets, catalog, accounts, transfers, analytics, notifications, meta, main.ts, Docker, deps.
Format: Decision / options / chosen / why / revisit when.

## SD1. Access control (IDOR)
Findings from grepping every repository/query-builder/raw-SQL call: every read/update/delete by id already includes `userId` in the where clause (`findOne({id,userId})`, `delete({id,userId})`, raw SQL subqueries filter `userId`). Gaps found:
- `expenses.create` / `budgets.create` with a client `id` did `findOneBy({id})` without userId → answers 409 "ID already in use" for another user's id (existence oracle). Chosen: still return 409 (we cannot insert a duplicate PK) but it is the same answer as any PK collision; the oracle only confirms a random UUID exists, which is unguessable. Accepted, documented.
- accountId/categoryId references: `assertOwned`/`assertCategory` already scope to user and return 400 "Unknown account" for another user's account. Chosen: keep 400 (a reference in a body is a validation error, the id of the *main* resource in the URL is what must be 404). Tests assert B never sees/uses A's account.
- Options for DB-level guarantee: (A) composite FK `(userId, accountId) → accounts(userId, id)`; (B) app check only. Chosen B + FK to accounts: composite FKs need a unique `(userId,id)` index on accounts and TypeORM sync does not model them; the app check is in the same request as the write and ids are unguessable UUIDs. Revisit when: a second code path writes expenses (sync endpoint, phase 3) — then add composite FK.
- Analytics aggregates: all scoped by userId (now SQL with `userId = $1` bound param).
Tests: `test/idor.e2e-spec.ts`, user B probes A's ids on every `:id` endpoint → always 404.

## SD2. Input validation
- Global `ValidationPipe`: `whitelist`, `forbidNonWhitelisted`, `transform`. **Implicit conversion turned off** (options: keep / off). It turned `"false"` into `true` for boolean query params and any object into the string `"[object Object]"` for `@IsString`; explicit `@Type`/`@Transform` is used where a query string needs conversion. Revisit: never.
- Dates: ISO only. Accept `YYYY-MM-DD` or a full ISO-8601 datetime, normalised to the `YYYY-MM-DD` string (the DB column is `date`; strings avoid the JS Date/timezone shift). Epoch numbers and free text are rejected. Years limited to 2000–2200.
- Ranges (`startDate/endDate`, `from/to`) must be ordered and ≤ 5 years.
- Pagination: `limit` default 50, max 100; `offset` 0..100000. Applied to expenses, income, transfers, budgets, notifications. Plain array response kept (no envelope) so clients do not break; clients page until a short page. (Options: cursor pagination — better for sync, deferred to phase 3.)
- Amounts: `IsNumber({maxDecimalPlaces:2, allowNaN:false, allowInfinity:false})`, `> 0`, `≤ 1e9` (column is numeric(12,2)). Filters min/maxAmount same rules.
- Strings: trimmed, max lengths already there; `searchTerm` has LIKE wildcards (`%`, `_`, `\`) escaped (otherwise a `%` search is a cheap full scan pattern and returns surprising rows). Category/payment-method names: trimmed + regex of letters/digits/space/`-&'.,`.
- Per-user caps (bounded storage and list sizes): 50 accounts, 200 categories, 50 payment methods.
- JSON body limit 100kb (explicit), urlencoded 10kb. Params: `ParseUUIDPipe` on every `:id`, `accountId` filters are `@IsUUID`.

## SD3. DB integrity
Prod runs `DB_SYNC=false`, so entity decorators alone never reach prod. Options: (A) adopt TypeORM migrations now; (B) idempotent bootstrap DDL (`CREATE … IF NOT EXISTS`, guarded `ADD CONSTRAINT`) run at startup; (C) manual SQL in the README.
Chosen: **B** (`src/common/db/schema-guard.service.ts`, one list of statements). Why: no migration infra to build/operate for a single instance; idempotent; works with sync on or off; failure of one statement (e.g. existing duplicate data) is logged loudly but does not stop the API. Table creation for new tables still needs the one-time `DB_SYNC=true` deploy (documented in README). CHECK constraints are added `NOT VALID` (enforced for new/updated rows, legacy rows not rescanned). Revisit when: a destructive/column-rename change is needed → real migrations.
Constraints: unique `(userId, lower(name))` accounts, unique `(coalesce(userId,zero-uuid), lower(name), type)` categories, `(coalesce(userId,…), lower(name))` payment methods, unique budgets `(userId, coalesce(category,''), startDate, endDate)`; CHECK amount>0 (expenses, incomes, transfers, budgets), openingBalance>=0, transfer from<>to, budget month 1..12 and end>=start; indexes `(userId,date)` on expenses/incomes/transfers, `(accountId)` on expenses/incomes, `(userId,"createdAt")` on notifications, `(userId,category)`/`(userId,startDate)` on budgets.
Unique violations: the app pre-check stays for a friendly message, but the **DB is the authority**: global exception filter maps Postgres `23505` → 409, `23503` (FK, e.g. delete account in use) → 409, `23514` (check) → 400, `22P02/22007/22003` → 400. Race-safe because no code path depends on check-then-insert alone.
FK ON DELETE: user → rows CASCADE (unchanged); account ← expenses/incomes/transfers `NO ACTION` (= restrict): an account with history cannot be deleted, matches D5 (409, archive instead).

## SD4. Money correctness
- Storage: `numeric(12,2)`; all summing is done in Postgres (`SUM(numeric)`, returned as text) instead of loading rows and adding JS floats. Analytics rewritten to `GROUP BY` SQL (also bounds memory: it used to load every row in the range).
- API shape: numbers in JSON (contract with the mobile app/D5 unchanged). Values are ≤ 1e9 with 2dp so `Number(text)` round-trips exactly; derived values (remaining, net, percent) are computed in integer cents then divided, rounding half away from zero to 2dp. Percentages round to 2dp.
- Transfers: one row, one INSERT → atomic by itself. Update validates both accounts and writes in a single transaction (`manager.transaction`). Balance read is a single SQL statement = one MVCC snapshot, so a concurrent transfer is either fully in or fully out. (Options: SERIALIZABLE / row locks on accounts — unnecessary, no read-modify-write on a stored balance exists by design D1.) Overdraft is allowed on purpose (credit cards, cash tracking); documented.

## SD5. Errors and logging
- Global exception filter (`src/common/filters/all-exceptions.filter.ts`): one shape `{statusCode, error, message, requestId}`. HttpExceptions keep their message (validation arrays included); DB errors are mapped as above with generic messages; everything else → 500 `Internal server error`. Stack/SQL/entity details only go to the server log, with the request id, never to the client, in every environment (not only production — the dev/prod difference is itself a bug source).
- Request id: `X-Request-Id` generated per request (incoming id accepted only if `[A-Za-z0-9-]{8,64}`), echoed in header and error body.
- Access log (`src/common/logging`): one line per request on finish: `method path status ms user=<id|-> rid=…`. Path is the route without query string (queries carry search terms); no headers, no body, no IP, no email, never tokens. Options: pino-http + redact (new dependency, bigger surface) vs. 20 lines of middleware → middleware; redaction is by construction (nothing sensitive is ever read), so there is no redact list to forget to update. Revisit when: structured JSON logs / shipping is wanted.

## SD6. HTTP hardening (main.ts)
- helmet: strict CSP `default-src 'none'; frame-ancestors 'none'` when Swagger is off; relaxed variant only when Swagger is enabled. `x-powered-by` disabled. HSTS stays (helmet default) — Caddy serves TLS.
- CORS: production default no origins; explicit methods and allowed headers (`Authorization, Content-Type, Idempotency-Key, X-Request-Id`), `X-Request-Id` exposed, `credentials` off, preflight cached 10 min. Dev stays permissive.
- `trust proxy`: main.ts calls S-A's `configureTrustProxy` (`src/common/security/trust-proxy.ts`, env `TRUST_PROXY_HOPS`, integer 0-3, default 1 in production, 0 otherwise) instead of a second implementation, so there is a single place that decides. Note the env name/default differ from the brief (`TRUST_PROXY`, default off); prod always sits behind Caddy, so 1 hop is the correct default there.
- Timeouts: `requestTimeout` 30s, `headersTimeout` 15s, `keepAliveTimeout` 65s (above Caddy's idle), so slowloris holds a socket for seconds not minutes. DB statement timeout belongs in `src/config` (S-A) — recommended `extra: { statement_timeout: 15000 }`.
- `enableShutdownHooks()` (SIGTERM from Docker drains requests and closes the pool).
- Health: `GET /health` → `{status:"ok"}` only. The old `GET /` "Hello World" is removed. No DB ping on purpose (unauthenticated endpoint must not amplify DB load).

## SD7. Supply chain and container
- `npm audit --omit=dev`: fixed what `npm audit fix` fixes without major bumps; remaining items listed in the README ("Known audit findings"), each with why it stays.
- Dockerfile: base pinned to `node:24-alpine3.22` (Active LTS; was floating `node:20-alpine`, Node 20 is EOL-bound). Build tools stay in the builder stage; the runner gets `node_modules` pruned to prod deps (no compilers, no npm cache). bcrypt moved 5 -> 6 (prebuilt binaries, drops `tar`/`node-pre-gyp`, the one critical audit item); the API (`hash/compare`) is unchanged. `USER node`. Healthcheck → `/health`.
- Compose (prod): `cap_drop: ALL`, `no-new-privileges`, `read_only: true` + `tmpfs: /tmp`, `mem_limit`, `pids_limit`, healthchecks on both services, db not published (already), db also hardened (`cap_drop ALL` + only the caps postgres needs: CHOWN, SETUID, SETGID, FOWNER, DAC_OVERRIDE; postgres writes to its volume + `/var/run/postgresql` tmpfs). Secrets via env only (`${VAR:?}` makes compose fail if unset rather than start with an empty password). `docker-compose.yml` is dev-only and binds to 127.0.0.1.
- Options for secrets: Docker secrets/files — better hygiene but the app reads env (S-A owns config); env from an untracked `.env` kept. Revisit when: multi-host.

## SD8. Notifications / analytics
Scoped by userId everywhere (verified, tested with two users). List bounded (limit ≤100). `GET /notifications` also *generates* notifications (a write on a GET, runs analytics queries): bounded by SQL aggregation now; left as is because the client relies on it. Revisit when: push/jobs exist.
