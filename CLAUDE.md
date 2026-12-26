# Flowance: notes for Claude Code

Personal-finance app. `mobile/` Flutter (offline-first, sqflite, provider), `server/` NestJS + TypeORM + Postgres, `web/` and `landing/` static/web. Overview: `README.md`. Decisions: `docs/DECISIONS.md` and `docs/decisions/*`.

## Commands

- Mobile (always through fvm): `cd mobile && fvm flutter analyze && fvm flutter test`. Dev run: `fvm flutter run --dart-define=API_BASE_URL=http://<lan-ip>:<port>`. Hot reload with `--pid-file=<file>` then `kill -USR1 $(cat file)` (reload) or `-USR2` (restart).
- Server: `cd server && npx tsc --noEmit && npm test`; e2e `npm run test:e2e -- --testTimeout=30000` needs Postgres (use a throwaway container on a free port, never the shared DB). Full e2e runs can flake under load (a different test each time); rerun the failing spec alone before suspecting code.
- Never run `npm run lint --fix` or a repo-wide formatter: it rewrites ~100 files.

## Rules of the house

- Record every non-trivial decision, with the alternatives compared, in `docs/decisions/` (add to `docs/DECISIONS.md` for cross-cutting ones). Decide and document; do not stall on questions you can default.
- Commit in small pieces. Never add `Co-Authored-By` or session-link lines. Never put a "Test plan" section in a PR. Push only to the working branch (`all-changes`), never to `master`, and only when asked. Deploying is also only on request.
- Do not read `.env*` files or print secrets. API keys live in server env only, sent in headers, never logged.
- Treat user data as private: logs never contain audio, transcripts, notes, drafts or emails.
- The private photo gallery and personal files of the owner are off limits when testing on a device; push your own test files and delete them afterwards. Never unlock the phone.
- Stop only processes you started (by PID). Other projects can run on the same machine and server.

## Mobile architecture

- Data is local first: `lib/core/local/` (sqflite, schema in `db_provider.dart`, currently v10), repositories in `lib/core/repositories/`, sync in `lib/core/sync/` (outbox, `/sync/push` and `/sync/pull`, tombstones, last-writer-wins). New entities go through the repository pattern.
- Schema changes are additive `if (oldVersion < N)` blocks plus the same in `onCreate`. Tables so far: v6 category order, v7 attachments, v8 currency snapshots, v9 voice notes, v10 transaction history.
- Add flow is a modal bottom sheet (`addSheetRoute`), one Account selector, system decimal keyboard.
- Voice: `lib/core/voice/` (recorder is 16 kHz mono WAV because the phone's AAC was rejected by Gemini; queue, autosave, notify) and `lib/screens/voice/`. Drafts are never saved without review, except the 24-hour auto-save of safe drafts.
- History: `lib/core/local/tx_history.dart`; every transaction write goes through `LocalStore` so the log row is in the same SQLite transaction. Reverts are logged, not erased.
- Pinned for Flutter 3.24: `connectivity_plus 6.0.5`, `record 6.0.0` with `record_android 1.3.3` override. Bump only with the Flutter version.
- Application id `com.syntaxkitchen.flowancee`. Do not change after release.
- Debug builds may use http; release builds require https (`SecureHttp`).

## Server architecture

- Modules under `server/src/modules/` (auth, expenses, income, transfers, accounts, catalog, budgets, sync, attachments, voice, ...). Errors carry a stable `code`.
- Production schema auto-sync is off (`DB_SYNC=false`); see `server/README.md` before deploying entity changes.
- Voice (`modules/voice/`): `POST /voice/parse` audio to Gemini, strict output guard (bad output is discarded whole and the user is asked to retry), input guards (duration, silence), per-user and global limits, circuit breaker, in-memory idempotency, `voice.outcome` log line without personal data. Model id is `VOICE_MODEL` (default `gemini-3.5-flash`; older ids can return 404 for new keys, check the key's model list first). Free-tier keys have a small daily quota; a provider 429 is reported as `VOICE_BUSY`.
- Dates in voice notes: the model reports the words only; our code resolves Bikram Sambat to AD (`voice.bs.ts`).

## Deploy (production)

Single host, Docker Compose (`server/docker-compose.prod.yml`, hardened: read-only fs, dropped caps). Procedure used so far: back up the DB (pg_dump) and the code directory, rsync `src` and config, set `DB_SYNC=true` for one boot only when entities changed, `docker compose up -d --build server`, check `/health`. The host is shared with other projects: touch only the `flowance-*` containers. API: `https://flowanceeapi.syntaxkitchen.com` through the shared host Caddy (`/opt/proxy/sites/flowance.caddy`) behind Cloudflare; see `docs/decisions/phase7-api-domain.md`. `TRUST_PROXY_HOPS=1` in the host `.env`. Reload Caddy with `docker exec proxy-caddy caddy reload --config /etc/caddy/Caddyfile` (validate first; it serves other projects).
