# Phase 2 — Mobile security decisions

Format: options / chosen / why / revisit when. Written before implementation. Follows D6 (idempotency) and D8 (mobile hardening) in docs/DECISIONS.md.

## M1. One HTTP path (`SecureHttp`) for the whole app
Audit: AuthService, ExpenseService, BudgetService, SavingGoalService and AnalyticsService all called `http.*` directly: no redirect control, tokens passed around as strings, no idempotency, no retry rules. The last four were dead code (only referenced from `main.dart`).
- A. Patch each call site. Easy to miss one later.
- B. **Chosen: `SecureHttp` (lib/core/services/secure_http.dart) is the only code that touches `package:http`.** `ApiClient` (authenticated JSON) and `AuthService` (login/register/refresh/logout) both use it. The dead services were deleted.
Rules enforced in one place: base URL must be https when `kReleaseMode`; the URL is always `baseUrl + path` (path must start with `/`, host re-checked after parsing); `followRedirects=false` and any 3xx is an error, so the bearer token cannot be sent to another host; 15 s timeout on every request; error bodies are never logged.
Revisit when: certificate pinning is added (it hooks in here, one client).

## M2. Idempotency key + retry (inside `ApiClient`, callers do nothing)
- A. Callers pass a key. Everyone forgets.
- B. **Chosen: `ApiClient.request` makes a UUID v4 once per call for POST/PUT/DELETE and resends the same key on the retry.** Server (D6) replays the stored response, so a retry after a lost response cannot duplicate.
- Retry: exactly one retry, only on network error/timeout, 5xx, 429; delay 300 ms + random jitter up to 250 ms; `Retry-After` (seconds) honoured, capped at 5 s (longer = give up, no hanging UI).
- **Never retried:** login, register, refresh, logout (password guessing amplification; refresh-token rotation: a blind retry of a refresh the server already processed looks like token reuse and kills the session). These go through `SecureHttp` directly with no retry layer.
- A fresh key per *call* (not per screen tap): sync/outbox re-sends later with a new key; entity upserts by client UUID are the second layer (D6-B).
Revisit when: the offline outbox (phase 3) exists; it should persist one key per queued item.

## M3. 401 handling
- **Chosen: single-flight refresh in `AuthService.refreshSession()`** (one shared Future; concurrent 401s await the same refresh). A request is replayed at most once after a refresh; a second 401 ends the session. No loops.
- Refresh answered 401/403 (expired or reused token) → `logout()` which wipes everything (M5) and raises `sessionEnded`; the app shell navigates to Login. Network failure during refresh keeps the session (user may be offline).
- Alternative considered: refresh proactively on token expiry (needs JWT parsing on device, clock dependence). Rejected, reactive is enough.

## M4. Token and PII storage
- Tokens: flutter_secure_storage with `AndroidOptions(encryptedSharedPreferences: true, resetOnError: true)` and `IOSOptions(accessibility: first_unlock_this_device, synchronizable: false)` (never iCloud keychain, never restored to another device). `resetOnError` avoids a permanently bricked app after a Keystore invalidation (user logs in again).
- Audit of SharedPreferences: `user` (email, name, phone = PII) and `accounts_cache` (account names/balances = financial) were there. **Moved both to secure storage**, with a one-time migration that deletes the old keys. Left in SharedPreferences: `preferences` (currency/theme/date format), `appLock` flag, budget alert thresholds, `accounts_last_used` (opaque id). None is secret.
- Alternative: put the caches in the SQLite DB. Rejected, needs schema change and the data is a small blob.
- minSdk raised 21 → 23: encryptedSharedPreferences needs API 23; Android 6+ is >99% of devices.

## M5. Local database encryption
Data at rest: expenses, budgets, goals in plain SQLite.
- A. **sqflite_sqlcipher / sqlcipher_flutter_libs.** Real encryption at rest independent of OS lock. Cost: `sqflite_sqlcipher` is a community fork that lags `sqflite`, replaces the plugin natively on both platforms, needs a key kept in secure storage, a plaintext→encrypted migration (`sqlcipher_export`), bigger binary, and I cannot test it here (no device). Wrong key handling = permanent data loss on a finance app.
- B. OS file protection only. iOS Data Protection class *Complete* on the DB directory (files are unreadable while the phone is locked); Android app-private storage is already sandboxed + file-based encryption since Android 10, plus `allowBackup=false` and explicit exclusion rules so `adb backup`/cloud backup/device transfer never contain it.
- C. Nothing.
- **Chosen: B, SQLCipher documented as accepted risk.** Threat covered: lost/stolen locked phone, backups, other apps. Not covered: rooted/jailbroken device while unlocked, forensic extraction with the passcode. Server holds the same data, and the main secret (tokens) is in the Keystore/Keychain.
- Implementation: DB moves from `Documents` (iOS: backed up to iCloud/iTunes) to `Application Support/secure` (created in AppDelegate with `NSFileProtectionComplete` and excluded from backup; files inherit the class); old DB is renamed into place on first start. Android: app files dir, excluded via data-extraction rules. Trade-off: with Complete protection the DB cannot be opened while locked, so there must be no background DB work (there is none; sync is foreground only). Revisit if background sync is added: use `CompleteUnlessOpen`.
- Revisit when: the app stores more sensitive data than amounts/notes, or a stable sqflite SQLCipher release exists for Flutter ≥3.27.

## M6. Wipe on logout / delete / forced logout
`wipeLocalData()` (one function): close + delete DB files, secure storage `deleteAll`, all SharedPreferences keys except the device-level `appLock` flag, temp export files. `AuthService.logout()` calls it, so every path (manual sign-out, password change, account delete, refresh failure) wipes. The profile screen still pushes unsynced rows first for a manual sign-out.

## M7. CSV export temp file
Written to the temp dir, **deleted in `finally` after the share sheet returns**, and any leftover `flowance-transactions-*.csv` is deleted at startup and in the wipe. Formula-injection escaping verified (`= + - @` and also tab/CR prefix added) and unit tested.

## M8. App lock
- Task switcher: iOS: cover the UI when lifecycle is `inactive` while lock is enabled. Android: `FLAG_SECURE` through a MethodChannel (`flowance/privacy`) set whenever the lock is enabled (also blocks screenshots, D8).
- Bypass review: no deep links/intent filters other than LAUNCHER; notification taps only open the app (no payload handling); orientation locked and the gate sits in `MaterialApp.builder` above every route, so nothing can route around it. State is in memory, so a cold start is always locked.
- Fixed: moving the clock backwards used to defeat the timeout (negative difference). A negative elapsed time now counts as expired.
- Failed biometrics: `local_auth` falls back to the phone PIN/pattern; the lock screen keeps a retry button. No app PIN exists, so nothing PIN-like is stored (only a boolean flag). A root-level attacker can flip the flag but could also read everything; accepted.
- Known limit: if the user removes every device credential, `isDeviceSupported` is false and the lock turns itself off (fail-open). Failing closed would lock the owner out of their own data with no recovery.

## M9. Input trust
- All JSON reaching the UI goes through typed helpers (`lib/core/json_safe.dart`): wrong-typed fields become defaults instead of throwing; lists drop non-object items; non-JSON/HTML responses become `ApiException`.
- Sync pull: one malformed row is skipped, not the whole sync.
- Text fields get length limits (`LengthLimitingTextInputFormatter`).
- No WebView, no `launchUrl`, no custom schemes. `image_picker` was unused → removed with its photo-library permission string.

## M10. Android/iOS config
- `network_security_config.xml` denies cleartext in main; the debug source set overrides it to allow cleartext for the LAN dev server. `usesCleartextTraffic` only in debug manifest.
- `dataExtractionRules` (API 31+) and `fullBackupContent` exclude everything. Only MainActivity is exported (LAUNCHER). No `debuggable`.
- iOS ATS: only `NSAllowsLocalNetworking` (dev LAN); release builds refuse http in code anyway.
- R8/ProGuard minify **not enabled**: plugin keep-rules (tink, gson for notifications) cannot be verified without a device; Dart obfuscation (`--obfuscate --split-debug-info`) is the documented release step. Revisit with a device-tested release build.
- Release signing currently falls back to the debug key when no `key.properties` exists. Must not be shipped; flagged.

## M11. Notifications
Reminder text is generic (no amounts). Android visibility set to `private` so the lock screen shows only the app name; iOS shows the generic text only. Notifications carry no payload and the tap handler does nothing but open the app.

## M12. Dependencies
`pub upgrade` within current constraints (http 1.7, uuid 4.7, provider, flutter_svg, etc.). Major bumps not taken (risk of API breaks without device testing): flutter_secure_storage 10 (new Android cipher, data migration), flutter_local_notifications 19, local_auth 3, share_plus 12, go_router (unused?) , intl 0.20, fl_chart. `flutter_secure_storage_macos` and `js` are discontinued transitive packages (not shipped on mobile). Revisit: schedule a dependency day with device testing.
