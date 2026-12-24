# flowance

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Local-first architecture

This mobile app follows a local-first approach: the primary data store is local (SQLite via `sqflite`).
Network sync will be added as an optional feature in future (e.g., for paid plans or multi-device sync).
To try the local-only flow, run the app without starting the server.

### Important packages
- `sqflite` & `path_provider` - local database
- `uuid` - generating IDs for offline records

### Notable files
- `lib/core/local/db_provider.dart` - DB initialization
- `lib/core/local/local_expense_repository.dart` - Local expense CRUD
- `lib/core/repositories/unified_expense_repository.dart` - local-first repository that can integrate remote sync later

### Developer notes
- Add new entities using the repository pattern to keep a consistent local-first flow.
- Implement `Remote[Entity]Repository` and `SyncService` when introducing server sync.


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
   fvm flutter build apk --release --obfuscate --split-debug-info=build/symbols --dart-define=API_BASE_URL=https://api.yourdomain.com
   ```
   Without `key.properties` the build still works but is signed with the debug key and must not be published.
4. The application id is `com.syntaxkitchen.flowance` (Android and iOS). Android ids cannot contain hyphens, so Syntax Kitchen is written without one. Do not change it after publishing: a different id installs as a different app.

## Features that depend on the phone

- **App lock** (Settings, Security): fingerprint, face or the phone's PIN when the app opens or returns after 30 seconds away. Needs a screen lock set on the phone.
- **Daily reminder** (Preferences, Summary reminders): a local notification at 8 pm. Android 13+ asks for notification permission when you turn it on.
- Notifications from the server (budget alerts, summaries) appear inside the app, under the bell. There is no push service.


## Release build (security)

```
fvm flutter build apk --release \
  --dart-define=API_BASE_URL=https://api.example.com \
  --obfuscate --split-debug-info=build/symbols
```
- The app refuses to start a release build whose `API_BASE_URL` is not `https://` (`SecureHttp`).
- `--obfuscate --split-debug-info` hides Dart symbol names; keep `build/symbols` privately to de-obfuscate crash traces (`flutter symbolize`). Same flags for `build ipa`.
- Sign with a real keystore (`android/key.properties`). Without one Gradle falls back to the **debug key**: never ship that.
- Security decisions: `docs/decisions/phase2-mobile.md`.
