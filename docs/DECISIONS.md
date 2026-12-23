# Flowance decision log

Every decision, including small ones: options compared, choice, why. Newest phase last.
Format: **Decision** / Options / Why / Revisit when.

Build order (fixed by the owner): 1) finish features, 2) security audit + fixes, 3) offline-first sync. Commit after each step.

---
## Phase 1 — Feature completion

### D1. Accounts and transfers
Need: move money between accounts (cash, bank, wallet, card).
- A. Transfer = two linked rows (an expense and an income) with a pair id. Reuses existing tables. But it inflates income/expense totals, budgets and insights unless every query filters pairs out; easy to forget; deleting one half corrupts data.
- B. **Chosen: separate `accounts` and `transfers` tables.** Transfers never count as income/expense. Balances are computed, never stored: `opening + income − expense + transfersIn − transfersOut` per account.
- C. Store a running balance column per account. Fast, but drifts on edits/deletes/sync conflicts.
Why B: correctness of totals is the whole product; computed balance can't drift and stays right after offline sync. Cost: one SUM query per account, fine at personal-finance volumes.
Expenses and income get a nullable `accountId`. Null = "no account" (all old data keeps working). A user's first account is created on demand; no forced migration.
Account fields: id, name (≤40, unique per user, case-insensitive), type (cash|bank|wallet|card|other), openingBalance (≥0, 2dp), archived. Archive instead of delete when it has history. Same currency as the user currency.
Revisit when: per-account currencies are needed.

### D2. Currency
- A. Per-transaction currency with FX rates. Needs a rate source, historical rates, conversion everywhere. Large, error-prone.
- B. **Chosen: one display currency per user, chosen from a built-in list (code, symbol, decimals, name), no conversion.** Already stored as `preferences.currency`; server validates against the list; app formats with the symbol/decimals; changing it relabels, it does not convert (the screen says so).
- C. Free-text currency symbol. No validation, inconsistent formats.
Why B: delivers "custom currency" with no external dependency. Revisit when: users track foreign-currency accounts.

### D3. Profile completion
Fields: first/last name, email (read-only), phone (optional), avatar = initials + colour (no image upload).
- Photo upload needs storage, size/type validation, image scanning, CDN: security surface and cost for little value now. Chosen: initials avatar. Revisit with object storage.

### D4. Insights completion
Compute on the server where the data is complete and on the device when offline. Add: income vs expense per period, previous-period delta, category breakdown, daily trend, savings rate, per-account balances, quarter view skipped (week/month/year cover it).

### D5. API contract (accounts/transfers), shared by server and mobile work
```
GET    /accounts                      -> [{id,name,type,openingBalance,balance,archived}]
POST   /accounts                      {name,type,openingBalance?}  -> account
PUT    /accounts/:id                  {name?,type?,openingBalance?,archived?}
DELETE /accounts/:id                  409 if it has transactions/transfers (archive instead)
GET    /transfers?from&to&accountId   -> [{id,fromAccountId,toAccountId,amount,date,note}]
POST   /transfers                     {fromAccountId,toAccountId,amount,date,note?}  (from != to)
PUT    /transfers/:id   DELETE /transfers/:id
expenses/income create+update accept optional accountId; responses include it.
GET    /meta/currencies               -> [{code,symbol,decimals,name}]
PUT    /users/profile                 {firstName?,lastName?,phone?}
```
