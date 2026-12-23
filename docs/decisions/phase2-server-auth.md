# Phase 2 — Server auth/session/idempotency/rate-limit decisions (agent S-A)

Format: options / chosen / why / revisit when. Written before implementing each item.

## A1. Idempotency implementation (builds on D6)
- Options: (a) global interceptor on every POST; (b) opt-in `@Idempotent()` decorator per route; (c) middleware.
- **Chosen (b)**: `@Idempotent()` = controller-level interceptor, added to every POST create (expenses, income, budgets, accounts, transfers, catalog) and `PUT /users/password`. Not on login/register/refresh (no user yet / tokens must differ per call).
- Table `idempotency_keys` (userId, key) unique. Claim = `INSERT ... ON CONFLICT DO NOTHING` (atomic, so two concurrent requests cannot both run). Row states: `in_progress` → `done`.
- Key must be a UUID (≤64 chars) else 400. Fingerprint = SHA-256 of method + path + canonical (sorted-key) JSON body. Mismatch → 422, in-flight → 409, done → replay (header `Idempotent-Replayed: true`).
- Cache 2xx and deterministic 4xx (not 408/429); 5xx/unknown errors delete the claim so the client may retry. A stuck `in_progress` row (crash) is reclaimable after 60 s. Response is stored after `instanceToPlain` so `@Exclude`d fields never reach the table.
- **Key optional for now**: old mobile builds do not send it; requiring it would break them. Header absent = old behaviour. No logging of keys/bodies. Revisit: make required once all clients ship keys (min app version).
- Purge: `@Cron` daily (@nestjs/schedule already installed), expiry 24 h.

## A2. Rate limiting (builds on D7)
- Throttler tracker: verify the Bearer JWT (HMAC only, no DB) → `u:<userId>`; otherwise `ip:<ip>`. Never trust an unverified `sub` (an attacker could burn someone else's bucket). Global guard runs before route guards so `req.user` is not available — hence self-verification.
- `configureTrustProxy(app)` in `src/common/security/trust-proxy.ts`: `trust proxy = TRUST_PROXY_HOPS` (default 1 in production, 0 otherwise). Exactly the Caddy hop; a bigger number lets clients spoof X-Forwarded-For. **Lead must call it in main.ts.**
- Login: in-memory per-(email, IP) failure counter. After 5 failures → 429 with `Retry-After`, doubling from 30 s up to 15 min; reset on success; entries idle >1 h are swept. Blocks even the correct password while blocked (otherwise it is no brake). Keyed on IP too, so an attacker cannot lock the victim out from another IP (D7: no hard lockout). Ceiling: memory only, single instance; Redis when >1 instance.
- Sensitive authenticated routes (change password, delete account) get a tight per-user limit (stolen-token password guessing).
- `THROTTLE_LIMIT` env overrides the global limit (tests).

## A3. Sessions / JWT
- Table `sessions` (id = session/family id, userId, refreshJtiHash, userAgent, ip, createdAt, lastUsedAt, expiresAt, revokedAt). Refresh token = JWT {sub, sid, jti}; only SHA-256(jti) is stored.
- Rotation: refresh atomically `UPDATE ... WHERE id=sid AND refreshJtiHash=hash(presented)`; success → new jti. If the presented jti is validly signed but not current → **reuse**: revoke that session (the family), record `refresh_reuse`, 401.
- Rejected alternative: a short grace window for double-submitted refreshes (lost response). Costs a replay hole; a lost response just forces re-login. Revisit if mobile reports spurious logouts.
- Access TTL default 15 m (was 1 h); access JWT carries `sid`; strategy checks session not revoked/expired and user active → logout / revoke is immediate.
- `iss=flowance`, `aud=flowance-api` (access) / `flowance-refresh` (refresh) verified; `algorithms: ['HS256']` pinned both for sign and verify. Old tokens without `sid` are rejected (one forced re-login after deploy). `users.tokenVersion` is no longer used (column kept; harmless, drop later).
- **Logout**: `POST /auth/logout` = this device only (what every client means by "log out"); new `POST /auth/logout-all` revokes all sessions. Password change revokes ALL sessions including the current one's old tokens, and returns 200 (empty) → client must log in again (simplest safe behaviour; avoids minting tokens from a PUT).
- `GET /auth/sessions`, `DELETE /auth/sessions/:id` (own only, 404 otherwise).
- Refresh lifetime stays 30 d sliding (each rotation re-issues). Revisit with an absolute cap if needed.

## A4. Passwords
- Policy (register + change): 8 ≤ length, ≤ 72 **bytes** (UTF-8; bcrypt silently truncates), not in embedded top-common list (~100), must not contain the email local part (≥3 chars), new ≠ current. Login only checks type/length (do not lock out older accounts).
- Register conflict: **keep explicit 409** "already exists". Generic message only helps if registration confirms by email (no email flow yet) — it would just confuse real users while the (email-enumerable) login/reset flows come later. Mitigation: 10/min/IP limit. Revisit when email verification ships → make register always 202 + email.
- Login stays constant-ish time (dummy bcrypt for unknown email) and identical 401 for unknown/wrong/inactive.

## A5. Users
- Profile update: dedicated route-level `ValidationPipe({whitelist, forbidNonWhitelisted})` (global strict mode could break old clients sending extra fields on other routes). DTO per D5: firstName, lastName, phone only. **Removed `email` and `profilePicture`**: email change with just a token = account-takeover step and has no verification flow (D3: email read-only); profilePicture accepted arbitrary URLs (D3: initials avatar).
- `financial-goals` was `any` → must be a plain JSON object ≤ 4 KB. `preferences.dateFormat` length-capped.
- Account delete: password required, one transaction: idempotency rows, security events (no FK), then the user row (all other tables cascade via FK; verified by e2e covering expenses, income, budgets, accounts, transfers, categories, sessions). A single `account_delete` event row (userId + time only, no IP/UA) is kept 90 d for audit.

## A6. Config
- `CORS_ORIGINS` parsed/validated in `environment.corsOrigins`: each must be a bare http(s) origin; `*` rejected; in production must be https. Exposed so main.ts uses `environment.corsOrigins` (lead to wire). Credentials are not enabled anywhere (Bearer tokens), but wildcard is refused regardless.
- JWT durations validated; refresh TTL ≥ access TTL. Production `DB_PASSWORD` of `postgres`/missing → warning (not fatal: could break an existing deploy).

## A7. Security events
- Table `security_events` (userId, type, ip, userAgent ≤200 chars, createdAt). Types: login_ok, login_fail, password_change, refresh_reuse, logout_all, account_delete. Never stores passwords/tokens/emails. `login_fail` for an unknown email is not stored (no owner; avoids unbounded attacker-driven growth) — the throttle covers it. Own events only via `GET /auth/security-events` (last 50). Retention 90 d (daily purge).
