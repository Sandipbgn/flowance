# Phase 4: the add/edit form is a bottom sheet

Feedback: "why different designs on the + page? maybe a bottom-up page / bottom sheet is better?" The form was a full page whose tall gradient header scrolled under the status bar, and Expense / Income / Transfer laid out their fields differently.

## Presentation

| Option | Verdict |
|---|---|
| A. Keep the full page, just tidy the header | Rejected. Still a different "shape" from every other quick action (date, category, account pickers are all sheets) and the status-bar handling stays per-screen. |
| B. `showModalBottomSheet` with a plain builder | Rejected. Callers use named routes with arguments and read the result (`true` / added count, `.then` reloads); a helper function would force every caller to change. |
| C. `DraggableScrollableSheet` | Rejected. The form has its own scrolling body and a fixed Save bar; a draggable-resize sheet fights the inner scroll view and the keyboard. |
| D. Dialog on wide screens, sheet on phones | Rejected. Two presentations to test; a width-capped sheet gives the same result. |
| E. **`ModalBottomSheetRoute` returned from `onGenerateRoute`** | **Chosen.** Route names, arguments and results are unchanged (`pushNamed` still returns the pop value). `isScrollControlled`, `useSafeArea` (so the notch / Dynamic Island is handled once, no extra top padding), ~94% tall (100% while the keyboard is up), top corners 28, scrim, and `constraints: maxWidth 720` which centres it on tablets / unfolded foldables like `ResponsiveFrame`. |

## Dismiss paths and the unsaved-changes guard
A route-level drag (`enableDrag`) or `Navigator.pop` bypasses `PopScope`, which would silently discard a typed amount. So `enableDrag` is **off**; instead the fixed header (handle, switch, amount strip) handles a downward fling and calls the same `_close()` that the Close button uses. Scrim tap and Android back go through `maybePop`, which `PopScope(canPop: !dirty)` intercepts and routes to `_close()` (the "Discard this entry?" dialog). A clean form closes directly. Tests cover swipe, scrim, system back and Close. A sheet has no iOS edge-swipe back gesture, so that path does not exist; this is reasoned, not device-tested.

## One frame, one body
- Fixed top: handle, one row (Close | Expense-Income-Transfer switch exactly centred with equal side slots | "N added"), amount on the indigo strip. Edit mode shows "Edit expense / income / transfer" in place of the switch. Only the form scrolls; Continue / Save stays fixed.
- Body order is the same in every mode: Category (or From/To for transfer) -> Date -> Account (not for transfer) -> Note -> Photos (not for transfer). Only the first block swaps (`AnimatedSwitcher`), the rest is inside an `AnimatedSize`, so switching mode keeps the amount, date and note and does not move the header.
- Short space (landscape, 320x568 with the keyboard up, < 480 px of body): the header scrolls with the form instead of staying fixed, so the Save bar always fits. Rejected: always-fixed header (overflows when the keyboard is up on small screens).
- `CategoryGrid` now sizes tiles from its own width, not the screen width, so it is correct inside the width-capped sheet.

## Stacking
The date sheet, category "More" sheet and account picker are ordinary `showModalBottomSheet` calls from inside the form, so they open on top of it. Manage categories still pushes a full page.
