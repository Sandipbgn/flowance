# Flowance

Personal-finance app: track income and expenses, accounts and transfers, budgets and saving goals, with an offline-first
mobile app and a small API that keeps phones in sync.

| Folder | What | Stack |
|---|---|---|
| `mobile/` | The app (Android, iOS) | Flutter 3.24 (Dart 3.5, run with `fvm`), provider, sqflite |
| `server/` | The API and sync | NestJS 11, TypeORM, Postgres |
| `web/`, `landing/` | Web client and marketing page | see `web/README.md` |
| `docs/` | Decisions, offline-first design, brand | Markdown |

## What the app does

- **Money:** expenses, income, transfers between accounts (Cash is created for you), budgets, saving goals, insights.
- **Add sheet:** a bottom sheet with a system keyboard, a date that stays between entries (arrows and a month/year jump), one Account selector, your own category order, and bill photos stored on the phone.
- **Voice entry:** say one or many transactions in Nepali, English or a mix. The server turns the recording into drafts, you review and edit them, then save. Recorded offline? The note waits on the phone, is processed when you are back online, and is auto-saved after 24 hours if you do not review it.
- **Change history:** every create, edit and delete of an expense or income is logged on the phone and can be reverted (Profile > Data > Activity log).
- **Currency change:** relabel only, or convert every amount at a typed or live rate, with a preview and a 24-hour undo.
- **Offline first:** everything works without a connection; changes queue and sync with last-writer-wins.
- **Security:** short-lived tokens with refresh rotation, per-account rate limits, idempotent writes, app lock, signed-in devices list.

## Run it

Server (needs Postgres; see `server/README.md` for every setting):

```bash
cd server
npm install
npm run start:dev          # http://localhost:3200
```

App on an Android phone over USB or Wi-Fi (debug builds may use plain http):

```bash
cd mobile
fvm flutter pub get
fvm flutter run --dart-define=API_BASE_URL=http://<your-computer-ip>:3200
```

Release builds must use an `https://` API address (the app refuses otherwise). Signing and release steps: `mobile/README.md`.

## Test

```bash
cd mobile && fvm flutter analyze && fvm flutter test
cd server && npx tsc --noEmit && npm test && npm run test:e2e   # e2e needs Postgres
```

## Voice entry setup

Set `GEMINI_API_KEY` on the server (absent = the feature is off and the mic is hidden). Audio goes to Google's Gemini API, is processed in memory and never stored. Model, limits and guards: `server/README.md`. Design: `docs/decisions/phase5-voice*.md` and `docs/decisions/phase6-*.md`.

## Docs

- `docs/DECISIONS.md`: every decision with the options compared, by phase.
- `docs/decisions/`: one file per piece of work (security, sync, add sheet, attachments, currency, voice, history).
- `docs/OFFLINE_FIRST.md`: how local data, the outbox and sync fit together.
- `docs/brand/`: logo source and exports (`mobile/tool/make_icons.py` regenerates the app icons).
