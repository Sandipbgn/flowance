<p align="center">
  <a href="http://nestjs.com/" target="blank"><img src="https://nestjs.com/img/logo-small.svg" width="120" alt="Nest Logo" /></a>
</p>

[circleci-image]: https://img.shields.io/circleci/build/github/nestjs/nest/master?token=abc123def456
[circleci-url]: https://circleci.com/gh/nestjs/nest

  <p align="center">A progressive <a href="http://nodejs.org" target="_blank">Node.js</a> framework for building efficient and scalable server-side applications.</p>
    <p align="center">
<a href="https://www.npmjs.com/~nestjscore" target="_blank"><img src="https://img.shields.io/npm/v/@nestjs/core.svg" alt="NPM Version" /></a>
<a href="https://www.npmjs.com/~nestjscore" target="_blank"><img src="https://img.shields.io/npm/l/@nestjs/core.svg" alt="Package License" /></a>
<a href="https://www.npmjs.com/~nestjscore" target="_blank"><img src="https://img.shields.io/npm/dm/@nestjs/common.svg" alt="NPM Downloads" /></a>
<a href="https://circleci.com/gh/nestjs/nest" target="_blank"><img src="https://img.shields.io/circleci/build/github/nestjs/nest/master" alt="CircleCI" /></a>
<a href="https://discord.gg/G7Qnnhy" target="_blank"><img src="https://img.shields.io/badge/discord-online-brightgreen.svg" alt="Discord"/></a>
<a href="https://opencollective.com/nest#backer" target="_blank"><img src="https://opencollective.com/nest/backers/badge.svg" alt="Backers on Open Collective" /></a>
<a href="https://opencollective.com/nest#sponsor" target="_blank"><img src="https://opencollective.com/nest/sponsors/badge.svg" alt="Sponsors on Open Collective" /></a>
  <a href="https://paypal.me/kamilmysliwiec" target="_blank"><img src="https://img.shields.io/badge/Donate-PayPal-ff3f59.svg" alt="Donate us"/></a>
    <a href="https://opencollective.com/nest#sponsor"  target="_blank"><img src="https://img.shields.io/badge/Support%20us-Open%20Collective-41B883.svg" alt="Support us"></a>
  <a href="https://twitter.com/nestframework" target="_blank"><img src="https://img.shields.io/twitter/follow/nestframework.svg?style=social&label=Follow" alt="Follow us on Twitter"></a>
</p>
  <!--[![Backers on Open Collective](https://opencollective.com/nest/backers/badge.svg)](https://opencollective.com/nest#backer)
  [![Sponsors on Open Collective](https://opencollective.com/nest/sponsors/badge.svg)](https://opencollective.com/nest#sponsor)-->

## Description

[Nest](https://github.com/nestjs/nest) framework TypeScript starter repository.

## Project setup

```bash
$ npm install
```

## Compile and run the project

```bash
# development
$ npm run start

# watch mode
$ npm run start:dev

# production mode
$ npm run start:prod
```

## Run tests

```bash
# unit tests
$ npm run test

# e2e tests
$ npm run test:e2e

# test coverage
$ npm run test:cov
```

## Deployment

When you're ready to deploy your NestJS application to production, there are some key steps you can take to ensure it runs as efficiently as possible. Check out the [deployment documentation](https://docs.nestjs.com/deployment) for more information.

If you are looking for a cloud-based platform to deploy your NestJS application, check out [Mau](https://mau.nestjs.com), our official platform for deploying NestJS applications on AWS. Mau makes deployment straightforward and fast, requiring just a few simple steps:

```bash
$ npm install -g @nestjs/mau
$ mau deploy
```

With Mau, you can deploy your application in just a few clicks, allowing you to focus on building features rather than managing infrastructure.

## Production settings

Set `NODE_ENV=production` and these environment variables (see `docker-compose.prod.yml`, which reads them from a `.env` next to it; compose refuses to start if a required one is missing):

| Variable | Required | Meaning |
|---|---|---|
| `JWT_SECRET`, `JWT_REFRESH_SECRET` | yes | Random, different, at least 32 characters. The server refuses to start otherwise. Generate with `openssl rand -hex 32`. |
| `DB_PASSWORD` | yes | Postgres password (the database is not published to the host). |
| `CORS_ORIGINS` | for browser clients | Comma-separated origins, e.g. `https://app.example.com`. Empty means no browser origin is allowed. The mobile app does not need CORS. |
| `ENABLE_SWAGGER` | no | `true` serves the API docs at `/api/docs` in production. Off by default. |
| `UPLOAD_DIR` | **yes** | Absolute path where attachment (bill photo) bytes are stored. In compose it is `/data/uploads` on the `flowance_uploads` volume; back that volume up with the DB (`docker run --rm -v flowance_uploads:/d -v $PWD:/b alpine tar czf /b/uploads.tgz -C /d .`). Dev/test default to `./uploads` / a temp dir. |
| `DB_SYNC` | no | Schema auto-sync is **off** in production. Set `DB_SYNC=true` for the one deploy that changes entities, then set it back to `false`. |
| `TRUST_PROXY_HOPS` | no | Reverse-proxy hops in front of the API (see `src/common/security/trust-proxy.ts`). |
| `GEMINI_API_KEY` | no | Turns on voice transactions (`/voice/*`). Absent = feature off (`GET /voice/status` says `enabled:false`, `POST /voice/parse` is a 503). Audio is sent to Google's Gemini API. Never logged. |
| `VOICE_MODEL` | no | Gemini model id, default `gemini-3.5-flash`. |
| `VOICE_MAX_SECONDS`, `VOICE_MAX_BYTES` | no | Recording caps, default 180 s / 6 MiB (6291456). |
| `VOICE_RATE_PER_MIN`, `VOICE_RATE_PER_HOUR`, `VOICE_RATE_PER_DAY` | no | Per-user limits on `/voice/parse`, default 10 / 60 / 100 (integers 1-100000). Every attempt counts. Over it: `429` + `Retry-After`. |
| `VOICE_MAX_CONCURRENT` | no | Provider calls in flight at once (whole server), default 4 (1-100). Over it: `503 VOICE_BUSY` + `Retry-After`. |
| `VOICE_DAILY_BUDGET` | no | Provider requests per UTC day (whole server), default 2000 (1-1000000), a cost kill-switch. Spent: `503 VOICE_BUSY` until the next UTC day. |
| `BIND` | no | Host interface for the API port. Default `127.0.0.1`: put a TLS reverse proxy in front. |

Sessions: `POST /auth/logout` and a password change revoke every access and refresh token of that user. Access tokens last 1 hour, refresh tokens 30 days.

### Voice transactions

`POST /voice/parse` (multipart `audio` + `context`) turns a voice note into transaction **drafts** (nothing is saved). Audio is processed in memory, never stored; logs never contain audio, transcripts or drafts. Throttled per user (10/min, 60/hour, 100/day). Design and contract: `docs/decisions/phase5-voice.md`, `docs/decisions/phase5-voice-server.md`; production guards (strict output guard, silence check, in-memory idempotency, concurrency/budget/circuit breaker, `voice.outcome` log line, new error codes): `docs/decisions/phase6-voice-guards.md`. All counters are per process: with several replicas every limit multiplies. Manual check against the real provider: `GEMINI_API_KEY=... npm run voice:eval -- memo.m4a` (add `--fake` to test the wiring without a key).

Accuracy suite over your own recordings (none are committed, they are private): `GEMINI_API_KEY=... npm run voice:suite -- ~/voice-cases` (`--fake` runs without a key). The folder holds pairs `<name>.<m4a|wav|mp3|ogg|webm|aac|flac>` + `<name>.expected.json`, e.g. `{"today":"2026-12-25","drafts":[{"kind":"expense","amount":500,"category":"food","date":"2026-12-01"}]}` (a bare array of drafts also works; `category` and `date` are optional and scored only when present; `date` is the AD date). It prints per-field accuracy, exact matches, rejects by error code (`VOICE_BAD_OUTPUT` = the guard discarded the result), p50/p95 latency. No transcripts are printed.

### Database schema in production (`DB_SYNC=false`)

Two different things, both documented in `docs/decisions/phase2-server-data.md` (SD3):

1. **New tables/columns (one time).** Deploy with `DB_SYNC=true` once (needed for tables added since the last sync, e.g. `accounts`, `transfers`, `notifications`, `idempotency_keys`). The sync tables/columns (`user_sync`, `sync_tombstones`, `sync_ops`, `saving_goals`, `rev` columns) are created by the boot-time SchemaGuard and need no DB_SYNC deploy; existing rows get a rev from the boot backfill, confirm the server is healthy, then set it back to `false` and `docker compose -f docker-compose.prod.yml up -d`. Take a backup first: `docker exec flowance-db pg_dump -U flowance flowance > backup.sql`.
2. **Constraints and indexes (every start, automatic).** `SchemaGuard` (`src/common/db/schema-guard.service.ts`) runs idempotent `CREATE ... IF NOT EXISTS` / `ADD CONSTRAINT` statements at boot: case-insensitive unique names (accounts, categories, payment methods), unique budget per category+period, `amount > 0` checks, `(userId, date)` indexes. No manual step. If legacy duplicate rows block a unique index, the boot log shows `SchemaGuard ... not applied: ...` and the API keeps running without that constraint. Find and fix duplicates, then restart:

```sql
SELECT "userId", lower(name), count(*) FROM accounts GROUP BY 1,2 HAVING count(*) > 1;
SELECT coalesce("userId"::text,''), lower(name), type, count(*) FROM categories GROUP BY 1,2,3 HAVING count(*) > 1;
SELECT coalesce("userId"::text,''), lower(name), count(*) FROM payment_methods GROUP BY 1,2 HAVING count(*) > 1;
SELECT "userId", coalesce(category,''), "startDate", "endDate", count(*) FROM budgets GROUP BY 1,2,3,4 HAVING count(*) > 1;
```

CHECK constraints are added `NOT VALID`: they apply to every new or edited row; old rows are not rescanned.

### API behaviour worth knowing

- Lists (`/expenses`, `/income`, `/transfers`, `/budgets`, `/notifications`) take `limit` (1-100, default 50) and `offset` (0-100000) and return a plain array; page until a response is shorter than `limit`.
- Dates are ISO only: `YYYY-MM-DD` (a full ISO datetime is accepted and cut to its date). Ranges (`startDate/endDate`, `from/to`, custom budgets) must be ordered and at most 5 years.
- Unknown JSON fields are rejected with 400. Errors always look like `{statusCode, error, message, requestId}`; the same id is in the `X-Request-Id` response header and the server log line.
- Liveness: `GET /health` returns `{"status":"ok"}`.
- JSON body limit 100 kB.

### Container

Image is pinned (`node:24-alpine3.22`), runs as `node`, read-only root filesystem with `/tmp` as tmpfs, all capabilities dropped, `no-new-privileges`, 512 MB / 200 pids limits, log rotation. Postgres is not published to the host. Rebuild after changing the pin and run `npm audit --omit=dev` + `npm run test:e2e`.

### Known audit findings (`npm audit`)

Fixed with `npm audit fix` and by moving `bcrypt` 5 -> 6 (removes `tar` / `node-pre-gyp`, critical, install-time only). Remaining, production dependencies:

- `glob` and `minimatch` inside `typeorm` (moderate, ReDoS on crafted *patterns*). The only fix is `--force`, which downgrades TypeORM to 0.0.x, i.e. a breaking rewrite. Not exploitable here: patterns are our own fixed entity paths, never user input. Revisit when TypeORM publishes a release with updated `glob`.

## Resources

Check out a few resources that may come in handy when working with NestJS:

- Visit the [NestJS Documentation](https://docs.nestjs.com) to learn more about the framework.
- For questions and support, please visit our [Discord channel](https://discord.gg/G7Qnnhy).
- To dive deeper and get more hands-on experience, check out our official video [courses](https://courses.nestjs.com/).
- Deploy your application to AWS with the help of [NestJS Mau](https://mau.nestjs.com) in just a few clicks.
- Visualize your application graph and interact with the NestJS application in real-time using [NestJS Devtools](https://devtools.nestjs.com).
- Need help with your project (part-time to full-time)? Check out our official [enterprise support](https://enterprise.nestjs.com).
- To stay in the loop and get updates, follow us on [X](https://x.com/nestframework) and [LinkedIn](https://linkedin.com/company/nestjs).
- Looking for a job, or have a job to offer? Check out our official [Jobs board](https://jobs.nestjs.com).

## Support

Nest is an MIT-licensed open source project. It can grow thanks to the sponsors and support by the amazing backers. If you'd like to join them, please [read more here](https://docs.nestjs.com/support).

## Stay in touch

- Author - [Kamil Myśliwiec](https://twitter.com/kammysliwiec)
- Website - [https://nestjs.com](https://nestjs.com/)
- Twitter - [@nestframework](https://twitter.com/nestframework)

## License

Nest is [MIT licensed](https://github.com/nestjs/nest/blob/master/LICENSE).

## HTTPS with Caddy

Keep the API on `127.0.0.1:3200` (the default `BIND`) and let Caddy terminate TLS. Point a DNS A record for your API host at the server, then add to the Caddyfile:

```
api.yourdomain.com {
    reverse_proxy 127.0.0.1:3200
}
```

If Caddy runs in a container, use the host address it can reach instead of `127.0.0.1` (for example `host.docker.internal:3200` or a shared Docker network and `flowance-server:3000`). Set `CORS_ORIGINS` to the web app's origin and rebuild the mobile app with `API_BASE_URL=https://api.yourdomain.com`.
