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

- **No rates shipped.** (Fetching was added on 2026-12-24, see Amendment below; before that the field started empty.) Without a live rate the hint is: "Use today's rate from your bank or a currency site".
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

## Amendment: live rate (2026-12-24)

The user explicitly asked for the current rate to be found online when converting. This overturns "no rates fetched". Shipping rates is still refused; a rate is only *suggested*, the typed field always wins and the preview/confirm/undo flow is unchanged.

Constraints: no API key and no account (a key shipped in an app is public), must cover NPR/INR/BDT/PKR and the app's 22 currencies, daily freshness is enough (this is a one-off conversion, not trading).

| Source | Verdict |
|---|---|
| **open.er-api.com** (ExchangeRate-API open endpoint, `GET /v6/latest/{CODE}`) | **Primary.** No key, ~160 currencies incl. all 22, updated once a day, documented JSON with `time_last_update_unix`. Needs attribution ("Rates by Exchange Rate API", shown small in the card) and is rate-limited per IP (fine for one lookup per conversion; cached last rate softens it). |
| **fawazahmed0 currency-api** via cdn.jsdelivr.net (`/npm/@fawazahmed0/currency-api@latest/v1/currencies/{code}.json`) | **Fallback.** No key, no limits, 200+ currencies incl. NPR, daily, CDN-hosted static files, different operator and host from the primary so one outage does not kill both. Community-run and unaudited, which is why it is second. |
| frankfurter.app (ECB) | Rejected: ECB reference rates have no NPR, BDT or PKR. |
| Flowance server proxy that caches rates | Best for privacy (provider sees only the server) and rate limits, and lets us swap providers without an app release. Rejected for now: needs a new endpoint, a deploy, and still a key-less upstream (so it would call the same two sources); it adds an availability dependency and the app is local-first. Revisit if the upstream limits bite or the provider mix changes. |
| Paid or keyed APIs (Open Exchange Rates, Fixer, CurrencyLayer, ...) | Rejected: the key would ship inside the app. |

Chosen: **open.er-api.com, then cdn.jsdelivr.net**, then the last good rate cached on the device (SharedPreferences, `fx.rate.FROM.TO`; public data, not secure storage), flagged "Last known rate from <date>", else manual entry. If a source lacks the pair directly the rate is crossed through its USD table.

Privacy, plainly: each request reveals the two currency codes (in the URL) and the device's IP address to the rate provider and its CDN. No account, token, amount or any finance data is ever sent, and nothing is sent unless the user picks Convert. It is the only third-party traffic the app makes.

Transport rules (`SecureHttp.getPublicJson`, the only code path for this; `package:http` is still imported only for transport): https only even in debug, host allow-list (`open.er-api.com`, `cdn.jsdelivr.net`), no Authorization header, cookies or custom headers, no redirects, 8 s timeout, body max 512 KB, JSON content type only, nothing logged. Sanity: finite, `1e-6 <= rate <= 1e6`, same-currency refused; an implausible answer counts as a failed source.

UI: opening Convert fetches automatically (never blocks manual entry; a closed sheet ignores late answers). The card shows `1 NPR = 0.00747 USD`, "Today's rate · from <source> · updated <date>", a Refresh button and "Use this rate". The field is auto-filled only when empty or still holding the filled value; a typed value is never overwritten and the card then says "You entered your own rate". A typed rate more than 10% from the live one shows a warning (not a block). Swap re-fills the inverse if the field still holds the live value.

Limits: one rate for all history (unchanged); the field takes 6 decimals, so a tiny rate like 0.00747 carries about 3 significant digits (use the swap button for 1 USD = 133.87 NPR precision).
