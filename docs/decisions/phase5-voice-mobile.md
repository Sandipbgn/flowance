# Phase 5: voice transactions, mobile side

Contract and trust model: `phase5-voice.md` (V1-V5). This file records the decisions made while building the app side. Files: `mobile/lib/core/voice/*` (models, context, files, recorder, service, draft mapping), `mobile/lib/screens/voice/*` (capture controller, recorder sheet, consent, review, settings row, entry flow).

## M1. Recorder package and Gradle
| Option | Verdict |
|---|---|
| `record` 6.2.1 (latest 6.x) | Rejected. Builds fail on Flutter 3.24: `record_android` >= 1.4.0 reads `flutter.compileSdkVersion` in its own `build.gradle`, which Flutter 3.24's Gradle setup does not provide ("Could not get unknown property 'flutter'"). Same class of break as the old image_picker 7.x. |
| `record` 7.x | Rejected. Needs Dart 3.12 / Flutter 3.44. |
| `flutter_sound`, `audio_waveforms` | Rejected. Larger native surface (flutter_sound pulls an FFmpeg-style stack and iOS pods), `audio_waveforms` is a widget library; we need only "write AAC to a file + amplitude". |
| **`record` 6.0.0 pinned exactly + `dependency_overrides: record_android: 1.3.3`** | **Chosen.** 1.3.3 hard-codes `compileSdk = 34`. `fvm flutter build apk --debug` verified green. Remove the override together with a Flutter upgrade (>= 3.29). iOS uses `record_ios` 1.2.1 (unchanged, not built here). |

`permission_handler` 11.3.1 was added too (also builds): `record.hasPermission()` cannot tell "denied" from "denied for good" and cannot open the settings page. It is used for exactly two things (Android `isPermanentlyDenied`, `openAppSettings`). Alternative rejected: no settings button, only text instructions (a dead end for the user). Android permission: `RECORD_AUDIO` only (merged manifest checked, nothing else added by the plugins). iOS: `NSMicrophoneUsageDescription` in plain language. There is no committed `Podfile`, so `PERMISSION_MICROPHONE=1` could not be set for permission_handler on iOS; we therefore never use its request path on iOS (the recorder asks, `openAppSettings` needs no macro).

## M2. Audio format and where it lives
| Option | Verdict |
|---|---|
| WAV/PCM 16 kHz | Rejected. 1.9 MB a minute: a 3-minute note would hit the 6 MB server cap and burn mobile data. |
| AAC-LC 44.1 kHz stereo 128 kbps (package default) | Rejected. 3x the bytes for no gain in speech recognition. |
| **AAC-LC m4a, 16 kHz mono 32 kbps** | **Chosen.** About 240 KB a minute, 720 KB at the 3-minute cap. Server accepts `audio/mp4`. Noise suppression requested from the OS (best effort). |

Storage: `<application support>/voice/v_<time>.m4a` (app-private, never shared storage; Android has `allowBackup=false`; iOS Application Support is in the device backup but the file only exists for the seconds of a recording, accepted like attachments). Alternatives: temp/cache dir (the OS may purge it, but also other tools can see it more easily; rejected), in-memory only recording (the plugin writes to a file, no stream-to-memory without raw PCM; rejected).
The file is read into memory and **deleted in the same step when recording stops**, so nothing is on disk during the upload; retry uses the bytes in memory; the bytes are dropped on cancel, success, non-retryable error and dispose. Also deleted: on cancel, on error, on logout (`wipeLocalData`), and an orphan sweep at app start (crash or kill while recording).

## M3. Limits, interruptions, lifecycle
- Cap 180 s (server `maxSeconds`, clamped 10-600, default 180): auto-stop, then the note is sent with the message "You reached the 3:00 limit. Sending what you recorded." Alternative: stop and wait for a tap (rejected: the user is mid-sentence and would lose nothing but time; sending is what they wanted). Minimum 1 s: shorter is discarded with "That was too short".
- The timer counts 200 ms ticks, not a stopwatch (testable with fake time, drift is irrelevant at this precision). `ponytail:` upgrade to a `Stopwatch` if second-accurate timing ever matters.
- Interruptions (phone call, another app takes the microphone): the plugin's `audioInterruption` default (pause) emits `RecordState.pause`; we stop and keep what was recorded and show "Send / Record again". Backgrounding (`AppLifecycleState.paused`) does the same. Alternatives: auto-send on interruption (rejected: the user may be away for minutes and the upload is a privacy event), keep recording through a call (rejected: OS prevents it and a recording that contains the call is worse), foreground service for background recording (rejected: extra permission, notification, Play review, for a feature that wants the screen open anyway).
- The sheet cannot be dismissed by scrim or swipe (a stray touch would silently destroy a long note). Cancel and Android Back both cancel (abort upload, discard recording).

## M4. Upload transport
- Multipart built in `ApiClient.postMultipart` and sent through the existing `SecureHttp.send` (only `SecureHttp` imports `package:http`): bytes body + `Content-Type: multipart/form-data; boundary=...`. Alternative: `http.MultipartRequest` (rejected: bypasses `SecureHttp.send`'s host pinning, redirect refusal and token rules, and would mean a second request path to audit).
- Cancel: `SecureHttp.send(abort:)` builds an `AbortableRequest` (http >= 1.5, pubspec raised from ^1.1.0; lock was already 1.7.0). Alternative: ignore the late answer only (rejected: keeps uploading 700 KB and paying the provider for a note the user threw away). The controller also ignores any late result.
- 90 s timeout, 401 -> single-flight refresh -> replay once (same `auth.refreshSession`), one `Idempotency-Key` per call. **No automatic retry** on network error / 5xx / 429 (the generic client retries once): a voice call is slow and costs money, so the user decides (Retry button). A retry is a new call with a new key.
- `ApiException` gained an optional `code` (the server's `VOICE_DISABLED` etc.). Error text shown to the user is always ours (`VoiceError.message`), never the server's string.
- Nothing logs audio, transcript, drafts or the context.
- The `context` part carries: local date, `tzOffsetMinutes`, display currency, the phone's language code, expense + income category names in the user's order (built-in names only appended while the defaults have no rows, same rule as the add form) and active account names; capped at 100 names of 60 chars. No ids, balances, amounts or history.

## M5. Status gating and consent
- `GET /voice/status` is cached 10 min on success, 1 min on failure; a failure or `enabled:false` hides the mic quietly (no error, no spinner); concurrent callers share one request; a mid-flow 503 `VOICE_DISABLED` hides it at once. Alternatives: ask on every sheet open (rejected: latency and load for a flag that changes rarely), cache for the session forever (rejected: a feature turned on server-side would stay hidden until restart).
- Consent: stored in SharedPreferences (`voice_consent`), removed by the existing logout wipe (it is an account cache, not a device key). Absent = never asked, so "Not now" stores nothing and asks again next time. Withdrawing = the Profile > App > "Voice entry" switch (false). Turning it back on shows the same disclosure again. Alternative: a server-side consent flag (rejected for this phase: the contract has none and the disclosure is about this device sending audio).
- Mic stays visible when consent is withdrawn (tapping it asks again). Alternative: hide it (rejected: discoverability; the user would have to know to go to Profile).

## M6. Entry points
- Add sheet: the mic is a 44 px glass button in the **right side slot** of the fixed top row (equal side slots, the Expense/Income/Transfer switch stays exactly centred; a test measures it). It gives way to the "N added" badge once entries were added in that sheet, and is absent in edit mode and in the voice-edit mode. Alternatives: a fourth segment (rejected: breaks the centred switch), a button in the form body (rejected: below the fold, buried), a floating button (rejected: covers the Save bar).
- Home `+`: long-press and a screen-reader custom action "Add by voice" (`AddFab`). The FAB's built-in tooltip is also a long-press recogniser and would compete, so the label is a `Semantics` label instead. When voice is unavailable the long-press is an ordinary press (as before). A hint for the long-press is not shown (the mic in the sheet is the discoverable path).
- After a voice save from the add sheet the sheet pops with `true` (so lists reload exactly like a normal save); anything typed in the form is left behind on purpose.

## M7. Review screen and the editor
| Option | Verdict |
|---|---|
| Inline editing of every field inside each card | Rejected. Re-implements category picker, date sheet, account chips, transfer pickers and their rules a second time. |
| **Reuse `AddTransactionScreen` as the editor** (`prefill:` -> pops the edited `DraftPrefill`, nothing saved) | **Chosen.** All pickers, keypad rules, "create category/account", transfers and the unsaved-changes guard come for free. Changes to the form are small and guarded by `_drafting`: Continue / photos / "keep this date" hint are hidden, the button reads "Done", switching kind clears the category (the user must choose), snapshot-based dirty check. Existing add-form behaviour and tests are unchanged (362 tests green). |
| Separate simplified edit dialog (amount + category only) | Rejected. The brief requires every field to be editable. |

Review rules: a card is saved only if ticked and valid (amount > 0; expense/income need a category; transfer needs two different accounts). A ticked invalid card is outlined in red with the reason and **disables Save** until it is fixed or unticked, with a hint under the bar (alternative: silently skip invalid cards, rejected: the user would believe they were saved). Unknown model categories are never kept (matched case-insensitively to the user's own spelling, else null). `suggestedNewCategory` is an explicit "Create category ... and use it" tap. Account default = last used, else Cash, else the only one (same helper as the form); the legacy method string = account name, description falls back to the category, exactly like `AddTransactionScreen._commit`. Dates are clamped to today. Warnings answered by an edit disappear (date edit clears DATE_GUESSED, etc.); FUNDED_BY_PREVIOUS stays (informational). BS dates show AD and BS (`BS 2083-08-15 · you said "१५ गते"`) only while the date is still the one the server computed. Currency mentions are never converted.
Saving goes through the normal local repositories (outbox path), one at a time; one failing card is reported and kept, the others are saved. Result: snackbar "Saved N transactions" with **Undo for 10 s** (deletes exactly the created ids, including those of an earlier partial save) and the screen returns to the previous one. Alternative: a full-screen summary page (rejected: an extra step for the common path; the snackbar survives the pop). Discard confirm appears only after an edit, an unticked card or a removal.
Saved rows carry only the note text the user sees; no audio, transcript, `ref` or confidence is stored anywhere.

## Verification
`fvm flutter test`: 362 passed (295 before), 1 skipped (pre-existing). New: `test/voice_logic_test.dart` (context builder, parsing of untrusted answers, the owner's 4-transaction golden example end to end, save + undo, error mapping, status cache/gating, consent, multipart wire format incl. 401 replay with the same key and no 5xx retry, file lifecycle) and `test/voice_widgets_test.dart` (recorder sheet states, permission states, cap, interruption, backgrounding, cancel/abort, every error, consent flow, Profile switch, add-sheet mic placement, Home `+`, review: edit/untick/warnings/force-pick/transfer/suggestion/swipe/discard/undo, no overflow at 320x568 and 1.5x text in light and dark). `fvm flutter build apk --debug` succeeds.

**Not verified (no device, no real server, no iOS build):** the real microphone, the system permission dialogs, audio quality/size of the real encoder, behaviour during a real phone call, the iOS Info.plist key and `record_ios`, `permission_handler` on iOS, and the end-to-end call against the real `/voice/*` endpoints (tests fake the server against the contract). Wallet/Budget tabs reload after a voice save via the same `_version` bump as the add sheet; Undo after leaving the screen deletes the rows but does not itself trigger that bump (those tabs refresh on their next visit/sync).

## Amendment: record WAV, not AAC (2026-12-25)

First real recording on the Android phone (17 s AAC-LC in an m4a, 32 kbps) was rejected by Gemini with
"the file or media data is empty, corrupted, or malformed", whatever mime type was sent (audio/mp4, aac, m4a, mpeg).
ffmpeg decodes the same file with "Input buffer exhausted" errors (damaged AAC packets from the device encoder), and
the same audio converted to WAV transcribed correctly (Nepali + English, amounts right).
Decision: the app records 16 kHz mono 16-bit WAV. Cost: 32 KB/s, so the 180 s cap is ~5.8 MB, under the server's 6 MiB limit.
Server still accepts m4a/mp3/etc for other clients.
