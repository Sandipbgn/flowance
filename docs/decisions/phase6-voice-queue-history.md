# Phase 6: offline voice notes, review inbox, change history

Date: 2026-12-25. Requested by the owner: record a voice note offline, keep it, upload when online, never save
the result straight away (drafts first), ask the user to review, auto-save after 1 day, and keep a log of every
edit that the user can revert.

## Decisions

### Voice queue (mobile)
- Offline (or upload failed with a retryable error) the recording is **kept** in the app-private no-backup dir
  (`<support>/voice/`), with a row in a new `voice_notes` table (DB v9): `id, path, recordedAt, durationMs, status
  (queued|processing|ready|saved|dismissed|failed), attempts, lastError, readyAt, resultJson, expiresAt`.
- Alternatives considered: keep in memory only (today; lost on close), store audio blob in SQLite (bloats DB, slow
  backups), store file + row (chosen: files stay out of the DB, row carries the state).
- **Retention:** audio is deleted the moment the parse succeeds, on dismiss, on logout, and at most 7 days after
  recording if it never got through. At most 20 queued notes (the recorder says so when full). Total WAV is ~32 KB/s.
- **Upload trigger:** app start, app resume, connectivity regained (`connectivity_plus`, already pinned), and a manual
  "Retry" on the note. No background service (no new permissions). One upload at a time; retryable errors back off
  (attempts counted, stop after 5, then status `failed` with a Retry button).
- **Dates are relative to when it was recorded**, not when it was uploaded: the request context `today` is the day of
  `recordedAt` ("yesterday" means the day before the recording). The server must accept a `today` up to 30 days in the
  past (it is clamped today; check `voice.dto.ts`/`voice.service.ts` and relax within a tested bound).
- Online recording keeps today's flow (review immediately). Only the offline/failed path goes to the queue.

### Review inbox
- When a queued note becomes `ready` its drafts are stored in `resultJson` (still **not** transactions).
- Home shows a banner "Voice note from <time> is ready to review (N entries). It will be saved automatically
  <when>" and a local notification **only if** a notification package already exists in `pubspec.yaml`; otherwise
  the in-app banner only (no new dependency for this).
- Tapping opens the existing `VoiceReviewScreen` pre-filled from `resultJson`, with a header note: "You recorded this
  on <date, time> while offline."
- **Auto-save after 24 hours from `readyAt`** (not from recording; a note processed days late still gets a full day to
  be reviewed). Runs on app start/resume (no background worker). Only drafts with a valid amount and kind are
  auto-saved; a missing category falls back to "Other"; drafts the model marked `AMOUNT_UNCLEAR` or with an invalid date
  stay in the inbox until the user reviews them. Auto-saved entries are tagged in the history log as `voice-auto`.
- After saving or dismissing, the note row becomes `saved` or `dismissed` and is purged after 30 days (history keeps
  the facts).

### Change history with revert
- New `tx_history` table (DB v10), written in the same SQLite transaction as every transaction change:
  `id, txId, at, action (create|update|delete|revert), source (manual|voice|voice-auto|currency|sync-pull), before
  JSON, after JSON, batchId, revertedBy`.
- Covers create, edit, delete, voice save/auto-save, currency conversion batches. Does not log changes that arrive
  from sync pull (they already have a server record); those are skipped to avoid doubling.
- **Revert** is itself a logged change, never an erase: undoing a create deletes the transaction (tombstone, synced),
  undoing an edit restores the `before` values, undoing a delete recreates the row with the same id. If the
  transaction changed again after the entry, the UI says so and requires confirming ("this will also undo later
  edits"). Voice batches can be reverted as one batch.
- UI: per-transaction "History" (on the transaction detail), plus Profile > Data > "Activity log" showing the latest
  entries with a Revert button. History is kept 180 days, capped at 5,000 rows, wiped on logout.
- History stays on the device (not synced) in v1; documented limit.
- Alternatives considered: event-sourcing all state (too large a change for the existing LWW sync), server-side audit
  (does not help offline and changes the contract), local append-only log (chosen).

## Out of scope
- Background upload while the app is closed, iOS/Android push, history sync across devices.

## Implementation notes (history)

- `tx_history` is DB v10 (independent `if (oldVersion < 10)` block; `schemaVersion` is 10, v9 = `voice_notes` from the queue work). Extra column `entity` (expense|income) so revert knows which table.
- Only **expenses and income** are logged. Transfers, accounts, budgets and goals are not "transactions" and are not in the log. A currency conversion still converts them, so "Revert all" on a currency batch restores transactions only; the dialog says so. The existing 24 h currency undo restores everything.
- Logging lives in `LocalStore` (new static `createIn/updateIn/removeIn`, used inside the existing SQLite transaction) so every repository call is covered. Repositories (and the `ExpenseRepository`/`IncomeRepository` interfaces) gained optional `{String source = 'manual', String? batchId}`; fakes in `test/` were updated to match.
- Revert goes through the same `LocalStore` in-transaction writers as the repositories (row + outbox + history in one transaction), not through the repository classes themselves, because it must also write the revert entry and `revertedBy` atomically. Undo create = delete (tombstone, or nothing if the create never synced), undo edit = restore `before`, undo delete = recreate with the same id. Reverting restamps `updatedAt`.
- "Changed again since" = the current row differs from the entry's `after` (or exists after a delete). One such entry in a batch blocks the whole batch until confirmed.
- A revert of a batch is itself logged as one batch (`Undo · N entries`). Reverts have source `manual`.
- Currency: one `batchId` per conversion run, source `currency`; the 24 h undo logs `revert` entries (source `currency`) and marks the original entries reverted.
- Retention (180 days, 5,000 rows) is pruned after every tracked write, revert and conversion; there is no timer.
- Logout wipe: the log is inside `flowance.db`, which `wipeLocalData` already deletes. `SyncEngine.clearAll()` (account switch) now also empties `tx_history`. The 180-day / cap rules are not applied on app start.
- Sync-pull / push-response writes bypass `LocalStore` and are therefore not logged (tested). A server-side change after an entry shows up as "changed again since".
- UI: Profile > Data > "Activity log"; a "History" button in the top right of the edit sheet for expenses/income (opens the same screen filtered to that transaction). Entries from one batch are grouped with a "Revert all" button.
- `saveReviewItems` (voice save) takes `source` (default `'voice'`) and creates one `batchId` per call. The auto-save path did not exist when this was written: it must call `saveReviewItems(..., source: 'voice-auto')`.

## Implementation notes (voice queue)
Changes from the plan above, and why:
- **Server `today` was not clamped at all** (the plan said it was): `VoiceContextDto.today` accepted any date 2000-2200. It is now accepted only from 30 days back to one day ahead of the phone's local day (one day of slack for a fast phone clock); otherwise `400 VOICE_BAD_CONTEXT`. The clock is `voiceClock` in `voice.service.ts` so tests can pin it. The response contract is unchanged.
- **Offline errors do not count as attempts.** Only server-side trouble (timeout, provider error, other) counts towards the 5. Otherwise five app starts without a network would turn a good recording into "failed". Rate limit and "voice disabled" do not count either; the run just stops.
- **Back-off is "one try per trigger"**, not a timer: a run stops at the first "try later" failure, and the next try is the next trigger (start, resume, network back, Retry). No columns for a next-try time.
- **`expiresAt` means different things per status:** queued/failed = when the recording is thrown away (recordedAt + 7 days), ready = when it is auto-saved (readyAt + 24 h), saved/dismissed = when the row is purged (+30 days). No extra column.
- **The mic is shown offline.** `GET /voice/status` used to hide the mic whenever it failed, which made offline recording impossible. The last good answer is now kept in SharedPreferences and used when the failure is a network one (not a 401/404). It is wiped on logout with the other prefs.
- **Orphan recordings** are removed by the queue at app start (only files no row points at). The old unconditional `deleteVoiceFiles()` at start-up would have deleted queued audio, so it is gone from `main.dart`; logout still removes the whole folder.
- **Any retryable failure while recording goes to the queue** (not only "offline"): the sheet says "Saved. We will process it when you are back online". With 20 notes already waiting it shows an error instead of dropping the recording.
- **Leaving the review screen keeps the note** (it is still auto-saved after 24 h); the inbox has an explicit "Delete" with a confirm. If a save only partly works, the drafts that were saved are removed from the note so they are not saved twice. A note with nothing left becomes `saved`.
- **Auto-save partial result:** the eligible drafts are saved, the others stay in the note (shown in the inbox until reviewed). A draft without a date also stays (the server always sends one, so this is only a safety net).
- **Notification:** `flutter_local_notifications` was already a dependency, so a plain "Voice note ready to review" notification (no amounts, no words) is shown when a note becomes ready while the app is running. It cannot appear while the app is closed (no background work, by design). Untested on a device.
- Auto-save writes transactions in one function, `autoSaveVoiceNote` in `mobile/lib/core/voice/voice_autosave.dart` (single call to `saveReviewItems`), where the history log can tag the source `voice-auto`.
