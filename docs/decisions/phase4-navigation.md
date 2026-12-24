# Phase 4: the last bottom-bar tab

Source: on-device feedback. "The last button, Settings, does not seem reasonable, maybe something else?" Identity, security and data already moved to the Profile page (`phase4-profile.md`), so the Settings tab was left as a grab-bag of rows.

## N1. What the 4th tab should be
| Option | Verdict |
|---|---|
| A. Keep **Settings** | Rejected. After the Profile move it holds six preference rows and a theme switch; a whole tab for things opened a few times a year. The Accounts and Saving goals rows buried in it were the most useful and the least visible. |
| B. **More** | Rejected. "More" is a label for "we did not decide"; it hides the content one tap deeper and teaches nothing about what is inside. |
| C. **Profile** (tab, not the avatar page) | Rejected. The avatar on Home already opens the Profile; a second entry duplicates it and the tab would still be rarely used. |
| D. **Wallet** (Accounts and Saving goals) | **Chosen.** Net worth, account balances, transfers and goal progress are what people check repeatedly, and they were missing from the bar. The Budget tab is about limits; Wallet is about the money itself. |

Consequences:
- Preference rows (Preferences, Categories, Notifications, Sync, Appearance, About) moved to a new **App** group on the Profile page, with their existing routes. Nothing is duplicated except the Accounts row in the Profile's Money group, which stays for the Accounts stat and opens the same screen.
- The old Settings screen (`profile_screen.dart`) is deleted. The legacy `/profile` route now opens the Profile page.
- The Budget tab icon changed to a pie chart because Wallet takes the wallet icon.
- Wallet reads only local data, reloads on sync (`ReloadOnSync`), and pull-to-refresh reloads then triggers a sync, like the other tabs.
- **Transfer** on Wallet opens the add form on its Transfer side through the new `AppRoutes.addTransfer` (`AddTransactionScreen(startAsTransfer: true)`). With fewer than two active accounts it is dimmed and explains why instead of opening a form that cannot save.
