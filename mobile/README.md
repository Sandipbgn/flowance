# Flowance mobile

Flutter app (Android and iOS). Offline first: everything is stored in SQLite and synced to the API when online.
Project overview: `../README.md`. Decisions: `../docs/decisions/`.

## Develop

```
fvm flutter pub get
fvm flutter analyze && fvm flutter test
fvm flutter run --dart-define=API_BASE_URL=http://<your-computer-ip>:3200
```

Hot reload from another terminal: start with `--pid-file=run.pid`, then `kill -USR1 $(cat run.pid)` (reload) or `kill -USR2 $(cat run.pid)` (restart).

## Local-first architecture

The primary data store is local (SQLite via `sqflite`, schema v10). Changes go through an outbox and sync with the server
(`/sync/push`, `/sync/pull`, last-writer-wins). Design: `../docs/OFFLINE_FIRST.md`. The app is fully usable without the server.

### Important packages
- `sqflite` & `path_provider` - local database
- `uuid` - generating IDs for offline records

### Notable files
- `lib/core/local/db_provider.dart` - DB initialization
- `lib/core/local/local_expense_repository.dart` - Local expense CRUD
- `lib/core/repositories/unified_expense_repository.dart` - local-first repository that can integrate remote sync later

### Developer notes
- Add new entities using the repository pattern to keep a consistent local-first flow.
- Schema changes are additive `if (oldVersion < N)` blocks in `db_provider.dart`, repeated in `onCreate`.
- Every expense/income write goes through `LocalStore`, which also writes the change-history row in the same transaction.

## Voice entry

Long-press the + button (or tap the mic in the add sheet). The app records 16 kHz mono WAV, sends it to `POST /voice/parse`, and
shows editable drafts; nothing is saved until you confirm. Offline, the recording waits on the phone and is processed later;
the Home banner asks you to review it, and valid drafts are auto-saved 24 hours after they are ready. The mic only shows when the
server reports voice as enabled (`GEMINI_API_KEY` set). Code: `lib/core/voice/`, `lib/screens/voice/`.

## Activity log

Profile > Data > Activity log lists every change to expenses and income made on this phone and lets you revert one entry or a
whole batch (a voice note, a currency conversion). Code: `lib/core/local/tx_history.dart`.


## Run on a phone (development)

```
fvm flutter build apk --debug --dart-define=API_BASE_URL=http://localhost:3200
adb reverse tcp:3200 tcp:3200   # the phone's localhost:3200 reaches the API on your computer over USB
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

Plain `http://` only works in debug builds. Release builds must use an `https://` API address.

## Release build

1. Create a signing key once and keep it somewhere safe (losing it means you cannot update the app):
   ```
   keytool -genkey -v -keystore ~/flowance-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias flowance
   ```
2. Create `android/key.properties` (git-ignored):
   ```
   storeFile=/Users/you/flowance-release.jks
   storePassword=...
   keyAlias=flowance
   keyPassword=...
   ```
3. Build (obfuscated; keep `build/symbols` to read crash reports):
   ```
   fvm flutter build apk --release --obfuscate --split-debug-info=build/symbols --dart-define=API_BASE_URL=https://flowanceeapi.syntaxkitchen.com
   ```
   Without `key.properties` the build still works but is signed with the debug key and must not be published.
4. The application id is `com.syntaxkitchen.flowancee` (Android and iOS). Android ids cannot contain hyphens, so Syntax Kitchen is written without one. Do not change it after publishing: a different id installs as a different app.

## Features that depend on the phone

- **App lock** (Profile, Security): fingerprint, face or the phone's PIN when the app opens or returns after 30 seconds away. Needs a screen lock set on the phone.
- **Daily reminder** (Preferences, Summary reminders): a local notification at 8 pm. Android 13+ asks for notification permission when you turn it on.
- Notifications from the server (budget alerts, summaries) appear inside the app, under the bell. There is no push service.


## Release build (security)

```
fvm flutter build apk --release \
  --dart-define=API_BASE_URL=https://flowanceeapi.syntaxkitchen.com \
  --obfuscate --split-debug-info=build/symbols
```
- The app refuses to start a release build whose `API_BASE_URL` is not `https://` (`SecureHttp`).
- `--obfuscate --split-debug-info` hides Dart symbol names; keep `build/symbols` privately to de-obfuscate crash traces (`flutter symbolize`). Same flags for `build ipa`.
- Sign with a real keystore (`android/key.properties`). Without one Gradle falls back to the **debug key**: never ship that.
- Security decisions: `docs/decisions/phase2-mobile.md`.
