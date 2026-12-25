# Phase 4: app logo

Decision (made without asking, per project rule). Mark: a rounded, one-stroke **F** (stem curves into the top arm, as money "flowing" forward) with a short middle arm that ends in a mint **coin dot** aligned under the top arm. White on the app's indigo gradient (#4F4FD8 to #7678F5); mint #7CF2C0 is the income-green family already used in the UI.

| Option | Verdict |
|---|---|
| Rounded one-stroke F + coin dot (chosen) | Reads at 29 px, unique silhouette, ties to the in-app palette, trivially drawn from 2 strokes and 1 circle (reproducible in `mobile/tool/make_icons.py`, master `docs/brand/logo.svg`). |
| Wallet or coin glyph | Generic; every finance app uses one. Rejected. |
| Rising chart arrow | Implies investing/trading, not everyday tracking. Rejected. |
| Wave / "flow" ribbon without a letter | Pretty, but unreadable as a brand at small sizes and not ownable. Rejected. |
| Monogram "FL" | Two letters turn to mush below 40 px. Rejected. |

Delivery: Android legacy rounded icon, adaptive icon (indigo background layer + mark kept inside the 66% safe zone) and a monochrome layer for themed icons; iOS full-bleed 1024 master with no alpha; in-app splash uses `assets/images/logo.png`; Android launch background and Android 12 splash background are #4F4FD8 (before: white + default Flutter logo). App label is now "Flowance".

Regenerate: `python3 mobile/tool/make_icons.py` (Pillow). Not verified on iOS (no Xcode).

## Application id (2026-12-24)

`com.example.flowance` -> `com.syntaxkitchen.flowancee` (Android `applicationId` + `namespace`, Kotlin package directory, iOS bundle id and its RunnerTests). The owner asked for "syntax-kitchen"; Android/Java package segments cannot contain hyphens, so the segment is `syntaxkitchen` (an underscore, `syntax_kitchen`, was rejected: awkward in store listings and bundle ids). This is a different app id, so a device with the old build keeps that app side by side until it is uninstalled; local data and the login do not carry over (data lives on the server after sync).
