# Phase 4: changing currency safely

Problem: D2 made currency a display label. Changing NPR to USD silently relabels every amount (Rs 5,000 becomes $5,000).
That is right only for someone who picked the wrong label at sign-up; for everyone else it corrupts their history.

## Alternatives

| | What | For | Against |
|---|---|---|---|
| 1. Relabel only (status quo) | symbol changes, numbers stay | trivial, no data risk | wrong for anyone who really switches currency; silent |
| 2. Convert everything at a typed rate, always | multiply every amount | right for a real switch | destructive, wrong for the "wrong label" case, one typo rewrites all data |
| 3. Per-transaction currency + display-time conversion | each row keeps its currency, rates applied on display | historically exact | needs a rate source (we refuse to ship/fetch rates: privacy, staleness), schema + server + wire change, every total needs rates; the D2 "Revisit when" case, still not now |
| 4. **Hybrid dialog (chosen)** | picking a currency opens a sheet: A = "already in NEW" (relabel), B = convert at a rate the user types, with preview, backup offer, exact undo | covers both real situations, nothing happens unless the user confirms, no external dependency, no server change | more UI; conversion is one rate for all history (not historical rates) |

Chosen: **4**. Default action is the non-destructive one; conversion needs a typed rate, a visible preview and a second confirmation.

## Rules

- **No rates shipped or fetched.** The field starts empty; hint: "Use today's rate from your bank or a currency site".
- **Rate** is exact: parsed from text into a rational (`BigInt` numerator/denominator), at most 6 decimals, `0 < rate <= 1,000,000`. A swap button flips "1 NPR = x USD" to "1 USD = x NPR" by inverting the rational, never a double.
- **Rounding**: each stored amount goes to integer cents, is multiplied as `cents * num / den` in BigInt and rounded half up (half away from zero for negatives). No floating-point drift. Totals are sums of converted rows, so they can differ by a few cents from converting the total; the sheet says so.
- **Scope**: expenses, income, transfers (`amount`), accounts (`openingBalance`), budgets (`amount`), goals (`targetAmount`, `currentAmount`). Rows whose value does not change are left alone.
- **Server limits** (all DTOs: amount `<= 1,000,000,000`, 2 decimals, positive for expense/income/transfer/budget/goal target). Preflight refuses the whole conversion, before writing anything, if any converted value would exceed the limit ("N amounts would pass 1,000,000,000. Use a smaller rate or relabel instead"). A positive amount that would round to 0.00 (invalid on the server) is raised to 0.01 and the preview says so.
- **Atomic and syncing like any edit**: one SQLite transaction rewrites rows, appends one outbox `update` op per row (normal coalescing: a pending create stays one create with the new payload; a frozen op is followed by a new one) and writes the undo snapshot. The sync engine already pushes at most 100 ops per request. The currency preference is then set through `PreferencesService.update` (queued + pushed, last write wins), the existing path; the server accepts it unchanged, no schema or API change.
- **UI never freezes**: rows are processed in chunks of 100 with a yield between chunks and a progress bar; the sheet cannot be dismissed while running.
- **Undo (24 h)**: the transaction also stores the old values of every changed row in `currency_snapshot_rows` (migration v8, additive, plus one `currency_snapshot` meta row). Undo restores a row only if its `updatedAt` still equals the value the conversion wrote (not edited, not deleted since), through the same outbox path, and sets the currency back. Rows edited since are left alone and reported ("12 restored, 3 edited since and left as they are"). Snapshot is deleted on successful undo, after 24 h (checked when the flow opens), when another conversion replaces it (warned first), when choosing "already in NEW" (relabel makes old undo meaningless), by `SyncEngine.clearAll`, and with the database file on logout/account deletion (`wipeLocalData`).
- **Crash safety**: if the app dies between the DB commit and the preference write, the active snapshot says which currency the data is in; opening the change flow reconciles the preference to it.
- **Sync interplay**: before converting the app runs one sync (single-flight, waits for a running one) so other devices see the pre-conversion state first when online. If ops are still unsynced (offline) it proceeds: everything is local-first. A static in-process lock refuses a second concurrent conversion/undo. Pull never overwrites rows that have outbox ops, so rows being converted are protected until pushed.
- **Other devices**: a second device that has unsynced edits in the old currency keeps them until it syncs, so it can briefly show mixed amounts; the sheet's fine print says this.
- **Backup**: the confirm step offers "Export a backup first" (existing CSV share flow, works offline).
- **No-op**: choosing the current currency does nothing; rate 1 is rejected in the sheet (use "already in NEW").

## Not done

Historical rates per day, per-transaction currencies, multi-currency accounts (D2 stays: revisit when users track foreign-currency accounts).
