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

## Visual redesign (after phone review: "reads generic")
Visuals only. Behaviour, routes, offline rendering and the stat keys are unchanged.

| Decision | Chosen | Weighed and rejected |
|---|---|---|
| Memorable element | **7-day ring around the avatar**: one arc per day, oldest first, today last and marked with a dot. Filled mint `#7CF2C0` when at least one expense or income exists that day, else white 25%. Pure `lastDaysLogged` in `profile_stats.dart` (same data as the streak, no extra query). Label in words: "5 of 7 days logged this week". Ring is announced as "Logged on 5 of the last 7 days". | A full-circle progress ring (a single number, no day detail); a streak flame badge (a gimmick); a 30-day heatmap (too dense for a header). |
| Header | Pinned `SliverAppBar` in a `CustomScrollView`: ring, name, email and chips at rest, small avatar + name when collapsed. Back stays left, round pencil (48px, tooltip "Edit profile") right. One 6% white F-mark watermark bottom-right. | Plain `ListView` hero (tall, scrolls away, no back bar); `NestedScrollView` (more moving parts for no gain). |
| Height | Max(28% of screen, 228px). On a 640px phone that is about 36%, because ring + name + chips + the tile overlap do not fit in 180px. Content sits in a `FittedBox(scaleDown)` with text scale clamped at 1.2, so large text shrinks the header content instead of overflowing. | Hiding the chips on small screens (loses the sync state). |
| Gradient | `#4F4FD8` to `#6264EE`, not `#7678F5`: white on `#7678F5` is about 3.6:1, on `#6264EE` about 4.6:1. Secondary text is white at 90%; chips sit on a black 22% pill so they stay above 4.5:1. "Member since" is now a full-strength chip ("Mar 2025"). | Keeping `#7678F5` and bolder text (still fails for the small text). |
| Stats | Four tiles in a row overlapping the hero by 36px (icon tile, tabular number, label). Falls back to a 2x2 grid when a tile would be under 70px wide or text scale is above 1.3. Tile heights are fixed (the overlap needs the height up front); numbers and labels use `FittedBox`. Labels shortened ("Transactions", "Day streak", "Accounts", "Bills"). | One card with four columns (no room for icons at 360px). |
| Sections | Row icon tiles tinted per section: identity indigo, money green, security amber, data slate, danger red. Quiet trailing values: currency code, account count, On/Off for app lock. Device count omitted (it needs the network). Delete account sits below a gap at the bottom of the Data card. Sign out is a full-width text button in the destructive colour. | Device count (would need a fetch on open, breaks offline-first). |
| Motion | The ring draws in once (700ms) on first open and is painted complete at once when `MediaQuery.disableAnimations`. No looping animation anywhere. | A pulsing "today" dot (looping, ignores reduced motion). |

Code: `profile_header.dart` (ring painter, hero, stat tiles), `my_profile_screen.dart` (sections), `profile_stats.dart` (`lastDaysLogged`, `ProfileStats.week`).
