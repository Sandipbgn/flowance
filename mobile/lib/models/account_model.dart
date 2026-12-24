enum AccountType { cash, bank, wallet, card, other }

AccountType parseAccountType(Object? raw) =>
    AccountType.values.firstWhere((t) => t.name == raw, orElse: () => AccountType.other);

double _n(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

class Account {
  final String id, name;
  final AccountType type;
  final double openingBalance, balance; // balance is computed by the server
  final bool archived;
  const Account({required this.id, required this.name, this.type = AccountType.other, this.openingBalance = 0, this.balance = 0, this.archived = false});

  factory Account.fromJson(Map<String, dynamic> j) => Account(
        id: '${j['id']}',
        name: '${j['name'] ?? ''}',
        type: parseAccountType(j['type']),
        openingBalance: _n(j['openingBalance']),
        balance: _n(j['balance']),
        archived: j['archived'] == true,
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'type': type.name, 'openingBalance': openingBalance, 'balance': balance, 'archived': archived};
}

class Transfer {
  final String id, fromAccountId, toAccountId;
  final double amount;
  final DateTime date;
  final String note;
  const Transfer({required this.id, required this.fromAccountId, required this.toAccountId, required this.amount, required this.date, this.note = ''});

  factory Transfer.fromJson(Map<String, dynamic> j) => Transfer(
        id: '${j['id']}',
        fromAccountId: '${j['fromAccountId']}',
        toAccountId: '${j['toAccountId']}',
        amount: _n(j['amount']),
        date: DateTime.tryParse('${j['date']}') ?? DateTime.now(),
        note: '${j['note'] ?? ''}',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'fromAccountId': fromAccountId,
        'toAccountId': toAccountId,
        'amount': amount,
        'date': date.toIso8601String().split('T').first,
        'note': note,
      };
}

// ---- pure logic (unit tested) ----

const kMaxAccountName = 40;
const kMaxOpeningBalance = 999999999.99;

List<Account> activeAccounts(List<Account> all) => [for (final a in all) if (!a.archived) a];

Account? accountById(List<Account> all, String? id) {
  for (final a in all) {
    if (a.id == id) return a;
  }
  return null;
}

/// Account preselected on Expense/Income: the last used one if still active, else Cash, else the only one, else none.
Account? defaultAccount(List<Account> all, String? lastUsedId) {
  final active = activeAccounts(all);
  final last = accountById(active, lastUsedId);
  if (last != null) return last;
  for (final a in active) {
    if (a.type == AccountType.cash || a.name.trim().toLowerCase() == 'cash') return a;
  }
  return active.length == 1 ? active.first : null;
}

/// From/To ids preselected in Transfer mode: From = default account (or the first), To = the first other one.
(String?, String?) transferDefaults(List<Account> all, String? lastUsedId) {
  final active = activeAccounts(all);
  if (active.isEmpty) return (null, null);
  final from = defaultAccount(all, lastUsedId) ?? active.first;
  final others = active.where((a) => a.id != from.id);
  return (from.id, others.isEmpty ? null : others.first.id);
}

(String?, String?) swapAccounts(String? from, String? to) => (to, from);

/// Why a transfer can't be saved yet, or null when it can.
String? validateTransfer({required String? fromId, required String? toId, required double amount}) {
  if (fromId == null) return 'Choose the account the money leaves.';
  if (toId == null) return 'Choose the account the money goes to.';
  if (fromId == toId) return 'Pick two different accounts.';
  if (!amount.isFinite || amount <= 0) return 'Enter an amount above zero.';
  return null;
}

/// Soft warning (never blocks): the amount is more than the source balance.
bool exceedsBalance(Account? from, double amount) => from != null && amount > from.balance;

String? validateAccountName(String raw, List<Account> existing, {String? exceptId}) {
  final n = raw.trim();
  if (n.isEmpty) return 'Type a name first.';
  if (n.length > kMaxAccountName) return 'Keep it to $kMaxAccountName characters or fewer.';
  if (existing.any((a) => a.id != exceptId && a.name.toLowerCase() == n.toLowerCase())) return '"$n" already exists. Pick another name.';
  return null;
}

/// Parses the opening balance text. Empty = 0. Null = invalid.
double? parseOpeningBalance(String raw) {
  final t = raw.trim().replaceAll(',', '');
  if (t.isEmpty) return 0;
  final v = double.tryParse(t);
  if (v == null || !v.isFinite || v < 0 || v > kMaxOpeningBalance) return null;
  return double.parse(v.toStringAsFixed(2));
}

double netWorth(List<Account> all) => activeAccounts(all).fold<double>(0, (s, a) => s + a.balance);
