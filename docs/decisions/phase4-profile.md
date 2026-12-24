# Phase 4: the Profile page ("the best profile page")

Source: on-device feedback. Tapping the round initials avatar at the top-left of Home did nothing, and there was no real profile: `screens/profile/profile_screen.dart` is the Settings tab. D3 in `docs/DECISIONS.md` (initials avatar, no photo upload) still holds.

## P1. Where the page lives and how it opens
| Option | Verdict |
|---|---|
| A. Make Settings the profile (bigger header card) | Rejected. Settings is the "app preferences" tab; mixing identity, security and data export there is what made it a 20-row list. |
| B. A profile tab in the bottom bar | Rejected. A 5th tab for something used rarely; the avatar already promises the page. |
| C. **A pushed screen `AppRoutes.me` (`/me`), opened from the Home avatar and from the Settings header row** | **Chosen.** One obvious home for identity, security and data. Pushed pages have a back arrow and iOS swipe-back, as everywhere else. |

Settings keeps only app preferences (Preferences, Categories, Accounts, Saving goals, Notifications, Sync, appearance, About). Edit profile, Change password, App lock, Export, Delete account and Sign out moved to the profile so each thing has exactly one place. The old private flows (sign out with the unsynced warning, delete dialog, change password) moved to `account_actions.dart` as functions, so the profile reuses them unchanged.

## P2. Photo avatar or initials
| Option | Verdict |
|---|---|
| A. Photo upload (camera/gallery) | Rejected. Same reasons as D3: storage, validation, scanning, CDN; the server has no endpoint for it. |
| B. **Large initials avatar with the deterministic per-name colour (`avatarColor`)** | **Chosen.** Zero new surface, works offline, identical to Home. |

## P3. The "motivating" stat: streak or days since the first transaction
| Option | Verdict |
|---|---|
| A. Days since first transaction ("Day 214") | Rejected as the headline. It only ever goes up, so it says nothing about behaviour, and it needs the oldest row (a full scan). |
| B. **Current logging streak** | **Chosen.** Rewards the habit that makes a finance app useful. |

Definition (`loggingStreak`, pure, unit tested): the number of consecutive calendar days, ending today, on which at least one expense or income exists with that date. Grace rule: if nothing is logged today yet, the streak ending yesterday still counts (the day is not over), so opening the app in the morning does not show a scary 0. Future-dated rows are ignored (they cannot make a streak). Dates are compared by local calendar day, so DST and time zones cannot skip a day. Transfers do not count (they are not spending or earning, the same rule as analytics).

Other stats: transactions = expenses + incomes (transfers excluded); accounts = non-archived accounts; bills attached = rows in `attachments`. All from local SQLite through the existing repositories (offline, no server). One failed query shows "—" for that tile instead of breaking the page.

## P4. Editing personal details
| Option | Verdict |
|---|---|
| A. New inline-editable form on the page | Rejected. Duplicates validation, dirty-discard and error handling already in `profile_sheets.dart`. |
| B. **Rows open the existing edit sheets (Edit button and name/phone rows)** | **Chosen.** Reuse. Email is read-only (no endpoint to change it). Edits need the network; the sheet already shows the friendly offline message and never spins forever. |

## P5. Signed-in devices
Server: `GET /auth/sessions` (items `{id, ip, userAgent, createdAt, lastUsedAt, expiresAt, current}`), `DELETE /auth/sessions/:id` (204), `POST /auth/logout-all` (204).
| Option | Verdict |
|---|---|
| A. Only a "sign out everywhere" button | Rejected. A stolen or lost phone needs "revoke that one", not "kill all including mine". |
| B. **List + per-device revoke (confirm) + "sign out everywhere"** | **Chosen.** |

Rules: the current session shows a "This device" badge and has no revoke button (Sign out does that, with its unsynced warning). "Sign out everywhere" warns about unsynced changes first, calls the API, then wipes this phone the same way as Sign out. A non-API failure is shown as offline ("You are offline"), an `ApiException` shows its message, both with Retry; no endless spinner. The device name is a best-effort label from the user agent (`Android phone`, `iPhone`, `Flowance app`, `Web browser`, else `Unknown device`) because the raw string is unreadable; the IP and "last used" are shown as the server sent them.

## P6. Offline behaviour of the page itself
| Option | Verdict |
|---|---|
| A. Block the page until the profile refreshes | Rejected. Offline-first: the page must open on a plane. |
| B. **Render from the stored user at once, refresh in the background (`getUserProfile` already falls back)** | **Chosen.** Only network actions (edit, password, devices) say they need a connection, in the row subtitle. |

## P7. Home "Latest" list
Raw ISO dates and a repeated category came from the title falling back to the category while the subtitle also began with it. Title = the description when it is non-empty and differs from the category (case-insensitive), else the category. Subtitle = `Category · Today / Yesterday / 12 Nov · Account`. Dates in another year use `PreferencesService.formatDate` (the user's chosen format) so they stay unambiguous. Lines are `maxLines: 1` with ellipsis so 1.5x text scale cannot overflow. The row needs the account id, which the local dashboard rows now carry (`accountId`); the server's `/dashboard` rows do not, so the account part is simply omitted there.
