# Phase 4: add-transaction form (real-phone feedback)

Source: first on-device test. Four complaints on the "+" page. Each item lists the options compared, the choice, and why.

## 1. Amount entry (keypad removed)

| Option | Verdict |
|---|---|
| A. Keep the custom keypad but collapsible | Rejected. Still a second input method to build and test, and it is what the user called "trash". |
| B. **Big tappable amount `TextField` in the header, system decimal keyboard** | **Chosen.** Native keyboard, paste works, accessibility works, no custom hit-testing. |
| C. Bottom sheet with a keypad opened on tap | Rejected. Same custom keypad, one more tap. |

Details:
- No autofocus, and `Continue` never touches focus. The keyboard opens only when the user taps the amount. If it was already open it stays open, which is what you want for 30 entries in a row.
- Sanitising stays in `applyKey` (unit tested). An `AmountFormatter` (`TextInputFormatter`) folds every character of the new text through `applyKey` starting from `0`. So the rules are identical to before: digits only, one `.`, max 9 integer digits, max 2 decimals, `.5` becomes `0.5`, leading zeros collapse. `,` is mapped to `.` because some locale keyboards show a comma.
- Layout: the header scrolls with the form (it lives inside the `ListView`), only the bottom bar (Continue / Save) is fixed. With the keyboard up on a 568 px phone there is nothing fixed that can overflow, and Save stays visible above the keyboard (`Scaffold` resizes).
- Rejected: keeping the header fixed and hiding the keypad when typing (the old behaviour). It overflows once the header, mode switch and bottom bar exceed the space above the keyboard.

## 2. Categories: reorder, add, edit, delete

### 2a. Where the order lives
| Option | Verdict |
|---|---|
| A. Order list in SharedPreferences | Rejected. Does not sync to other devices; the user asked for it to follow them. |
| B. Order inside the preferences object on the server | Rejected. That object is not part of the sync protocol (LWW PUT, owned by another module); a second sync path for one list. |
| C. **`sortOrder` integer column on the category entity** (server + client, DB v6) | **Chosen.** Rides the existing push/pull and tombstones. Old rows without it read as `0` (`NOT NULL DEFAULT 0`), ties are broken by name, so they keep working. |

A reorder writes a dense `1..n` sortOrder for the type in ONE local transaction (one outbox `update` per row that actually moved). Server upserts are full snapshots, so a re-sent op is idempotent.

### 2b. Default categories
Defaults are not DB rows (server has `userId = null` rows that are not synced).
| Option | Verdict |
|---|---|
| A. Keep defaults virtual, store only a name-list order | Rejected. Needs a second synced list; can't hide or edit a default. |
| B. Materialise defaults as local rows with random ids | Rejected. Two devices each create `food` with different ids, the second push is `NAME_TAKEN` and lands in "Needs attention". |
| C. **Materialise defaults once as ordinary rows with a deterministic id (UUIDv5 of `type:name`)** | **Chosen.** Two devices produce the same id, so the second push is a harmless upsert of the same row. |

Rules:
- Seeding runs lazily inside `getCategories`, only after the first full pull (`sync_state.initialSyncDone = 1`), so a second device first receives what the first one did. It is idempotent: skips any default that already has a row of the same type+name (legacy custom `food` rows are respected), and records `defaultCategoriesSeeded` in `sync_state` so a default the user deleted ("hide") never comes back.
- Per type, if a default-id row already exists (pulled from another device), nothing is created, so a default hidden on device 1 is not resurrected by device 2.
- Residual edge: a user who deleted every default on one device and then logs in on a fresh device gets them re-seeded; the server answers `DELETED` for those ids (Needs attention, Discard). Not worth a protocol extension.
- Before seeding is possible (initial sync not done, e.g. tests), the UI falls back to the built-in names so the form is never empty.
- Server: a user row may now **shadow** a default of the same name (previously `NAME_TAKEN`). The DB unique index already scopes by `COALESCE(userId, nil)`. `GET /categories` hides a default when the user has a row of that name. `assertCategory` is unchanged. The old test that expected `409` for creating `food` now expects `201` and a `409` on the second attempt.
- Initial order: food, transportation, housing, utilities, entertainment, healthcare, personal (the quick grid shows the first 7), then insurance, education, savings, debt, other. Income: salary, freelance, business, investment, gift, other. The old manage screen listed `interest` for income; the server default is `investment`, so `investment` is used.

### 2c. Rename
Transactions and budgets reference a category by NAME.
| Option | Verdict |
|---|---|
| A. Rename and rewrite every transaction + budget | Rejected. Thousands of outbox ops, races with other devices, and the server would need the same cascade. |
| B. Rename and leave history under the old name | Rejected. Silently splits reports into two categories. |
| C. **Rename only while nothing uses the name; otherwise the name is locked** (UI explains, user can hide it and add a new one) | **Chosen.** Cheap, safe, enforced on the client and again on the server (`409 CATEGORY_IN_USE`). Icon is derived from the name, there is no stored colour, so "edit" = the name. |

### 2d. Which order wins
The quick grid and More sheet use the user's order exactly. "Recent" stays as a section at the top of More. The old "most used first" ranking of the grid is dropped for categories (it made the grid unpredictable). The first category in the user's order is preselected.
Rejected: blending usage and manual order. Unpredictable, and it is the thing the user complained about indirectly.
A selected category outside the first 7 still replaces the last tile so the selection is visible (existing behaviour, kept).

### 2e. Where it is managed
"Manage categories" action in the More sheet, and the existing Settings screen (`manage_catalog_screen`) is extended. Both open the same screen. Drag handles (`ReorderableListView`, explicit handles, so scrolling is not hijacked), tap to edit/delete, add via FAB, delete with confirm + Undo snackbar. The old Payment tab is removed (see 4). Search is removed: reordering a filtered list is ambiguous and the lists are short.

## 3. Date entry

| Option | Verdict |
|---|---|
| A. Stock `showDatePicker` | Rejected (the complaint). Year scroll from 2015, 3+ taps per entry. |
| B. Text field `dd/mm/yyyy` | Rejected. Error-prone, locale parsing, keyboard switching. |
| C. **Sticky date + prev/next-day arrows + purpose-built sheet** (month grid, month/year jump, Today/Yesterday) | **Chosen.** For 30 entries on 23 Nov: pick once, Continue 30 times. |

- Sticky: `Continue` resets only amount and note.
- Row: `‹  Sat, 23 Nov 2024  ›`. Next is disabled on today (no future dates). Label order follows the preference: `MM/DD/YYYY` gives `Sat, Nov 23, 2024`, the other two give `Sat, 23 Nov 2024`. Sub-line: Today / Yesterday / `N days ago`.
- `lib/widgets/date_sheet.dart`: pure helpers (`monthCells`, `shiftMonth`, `canGoNext`, `clampToToday`, `formatLongDate`, `relativeDay`) unit tested; the sheet has a month view and a month/year jump view. Sunday-first week.

## 4. One Account selector

| Option | Verdict |
|---|---|
| A. Keep both, link them | Rejected. Two controls for one fact. |
| B. Drop accounts, keep payment methods | Rejected. Balances/transfers depend on accounts. |
| C. **One "Account" (expense) / "Received in" (income) selector; payment method derived** | **Chosen.** |

- `paymentMethod` / `receivingMethod` = account name lower-cased (analytics and server contract unchanged). Server `assertMethod` now also accepts the name of one of the user's accounts (otherwise every `esewa` expense would be rejected as an unknown payment method).
- Quick chips: the 3 most used accounts (by history of `accountId`), with **Cash always pinned** and the selected account always visible, then `More` (full sheet with search and Add account, plus "No account").
- Default selection: last used (remembered, device-local) → Cash → the only account.
- Editing an old row that has only a `paymentMethod` (no account): the selector matches an account by name; if none, shows the old method as a selected read-only chip ("Card (old)"), and the method is kept unless the user picks an account.
- Transfers keep their From/To slots. `defaultAccount` now prefers Cash over "no account".

### Cash account
| Option | Verdict |
|---|---|
| A. Create Cash on the server at registration | Rejected. Offline-first: the app must have it before any network. |
| B. Seed locally with a random id | Rejected. A second device seeds another one, `NAME_TAKEN` on push. |
| C. **Seed locally with a deterministic id (UUIDv5 `account:cash`), only after the first full pull, only if no account named cash exists, once (`cashAccountSeeded` flag)** | **Chosen.** Same id on every device so pushes are upserts; an existing server "Cash" arrives by pull first, so nothing is created; deleting it never resurrects it. |

Residual: a user who manually creates an account called Cash on device A while device B is offline and seeding on another fresh install could still hit `NAME_TAKEN`. It lands in Needs attention (existing behaviour for duplicate account names).

### Payment methods screen
The Payment tab in Settings is removed (it managed the thing this change makes redundant). Existing payment-method rows still sync and still validate old transactions.
