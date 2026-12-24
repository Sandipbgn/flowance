import '../json_safe.dart';

typedef Row = Map<String, Object?>;

/// Maps one synced entity between its SQLite row and the sync `data` shape (OFFLINE_FIRST.md wire contract).
class EntitySpec {
  final String entity, table;

  /// Row → wire `data` (no id, no timestamps).
  final Json Function(Row) toData;

  /// Wire record → row, or null when this client cannot represent it (it is then ignored).
  final Row? Function(String id, Json data) fromData;
  const EntitySpec(this.entity, this.table, this.toData, this.fromData);
}

/// Money on the wire has at most 2 decimals (server: maxDecimalPlaces 2); 0.1 + 0.2 must not become 0.30000000000000004.
Object? _m(Object? v) => v is num ? (v * 100).round() / 100 : v;

String _now() => DateTime.now().toIso8601String();
String _ts(Object? v) => DateTime.tryParse('$v') != null ? '$v' : _now();
String _day(Object? v) {
  final s = '$v';
  return s.length >= 10 && DateTime.tryParse(s.substring(0, 10)) != null ? s.substring(0, 10) : _now().substring(0, 10);
}

Row _stamps(Json d) => {'createdAt': _ts(d['createdAt']), 'updatedAt': _ts(d['updatedAt'])};

final specExpense = EntitySpec(
  'expense',
  'expenses',
  (r) => {
    'amount': _m(r['amount']),
    'description': r['description'],
    'category': r['category'],
    'date': r['date'],
    'tags': r['tags'],
    'paymentMethod': r['paymentMethod'],
    'note': r['note'],
    'accountId': r['accountId'],
  },
  (id, d) => {
    'id': id,
    'amount': jNum(d['amount']),
    'description': jStr(d['description']),
    'category': jStr(d['category'], 'other'),
    'date': _day(d['date']),
    'tags': jStrOrNull(d['tags']),
    'paymentMethod': jStrOrNull(d['paymentMethod']),
    'note': jStrOrNull(d['note']),
    'accountId': jStrOrNull(d['accountId']),
    ..._stamps(d),
  },
);

final specIncome = EntitySpec(
  'income',
  'income',
  (r) => {
    'amount': _m(r['amount']),
    'description': r['description'],
    'category': r['category'],
    'date': r['date'],
    'receivingMethod': r['receivingMethod'],
    'note': r['note'],
    'tags': r['tags'],
    'accountId': r['accountId'],
  },
  (id, d) => {
    'id': id,
    'amount': jNum(d['amount']),
    'description': jStr(d['description']),
    'category': jStr(d['category'], 'other'),
    'date': _day(d['date']),
    'receivingMethod': jStrOrNull(d['receivingMethod']),
    'note': jStrOrNull(d['note']),
    'tags': jStrOrNull(d['tags']),
    'accountId': jStrOrNull(d['accountId']),
    ..._stamps(d),
  },
);

final specTransfer = EntitySpec(
  'transfer',
  'transfers',
  (r) => {
    'fromAccountId': r['fromAccountId'],
    'toAccountId': r['toAccountId'],
    'amount': _m(r['amount']),
    'date': r['date'],
    'note': r['note'],
  },
  (id, d) => {
    'id': id,
    'fromAccountId': jStr(d['fromAccountId']),
    'toAccountId': jStr(d['toAccountId']),
    'amount': jNum(d['amount']),
    'date': _day(d['date']),
    'note': jStrOrNull(d['note']),
    ..._stamps(d),
  },
);

final specAccount = EntitySpec(
  'account',
  'accounts',
  (r) => {'name': r['name'], 'type': r['type'], 'openingBalance': _m(r['openingBalance']), 'archived': r['archived'] == 1},
  (id, d) => {
    'id': id,
    'name': jStr(d['name']),
    'type': jStr(d['type'], 'other'),
    'openingBalance': jNum(d['openingBalance']),
    'archived': d['archived'] == true ? 1 : 0,
    ..._stamps(d),
  },
);

final specBudget = EntitySpec(
  'budget',
  'budgets',
  (r) => {'amount': _m(r['amount']), 'category': r['category'], 'month': r['month'], 'year': r['year']},
  (id, d) {
    // Overall (category-less) and custom-period budgets only exist server-side; the app's model is monthly per category.
    if (d['category'] is! String) return null;
    final y = jInt(d['year']), m = jInt(d['month']);
    if (m < 1 || m > 12 || y < 2000) return null;
    if (d['startDate'] != null && d['endDate'] != null) {
      final lastDay = DateTime(y, m + 1, 0).day;
      final full = '${d['startDate']}'.startsWith('$y-${m.toString().padLeft(2, '0')}-01') &&
          '${d['endDate']}'.endsWith('-${lastDay.toString().padLeft(2, '0')}');
      if (!full) return null;
    }
    return {'id': id, 'amount': jNum(d['amount']), 'category': d['category'], 'month': m, 'year': y, ..._stamps(d)};
  },
);

final specGoal = EntitySpec(
  'goal',
  'saving_goals',
  (r) => {
    'name': r['name'],
    'targetAmount': _m(r['targetAmount']),
    'currentAmount': _m(r['currentAmount']),
    'targetDate': r['targetDate'],
    'description': r['description'],
    'iconName': r['iconName'],
  },
  (id, d) => {
    'id': id,
    'name': jStr(d['name']),
    'targetAmount': jNum(d['targetAmount']),
    'currentAmount': jNum(d['currentAmount']),
    'targetDate': _ts(d['targetDate']),
    'description': jStrOrNull(d['description']),
    'iconName': jStrOrNull(d['iconName']),
    ..._stamps(d),
  },
);

final specCategory = EntitySpec(
  'category',
  'categories',
  (r) => {'name': r['name'], 'type': r['type'], 'sortOrder': r['sortOrder'] ?? 0},
  (id, d) => {'id': id, 'name': jStr(d['name']), 'type': jStr(d['type'], 'expense'), 'sortOrder': jInt(d['sortOrder']), 'createdAt': _ts(d['createdAt'])},
);

final specPaymentMethod = EntitySpec(
  'paymentMethod',
  'payment_methods',
  (r) => {'name': r['name']},
  (id, d) => {'id': id, 'name': jStr(d['name']), 'createdAt': _ts(d['createdAt'])},
);

/// Attachment metadata (the bytes are separate). Immutable on the server. A row coming from the wire has no local
/// file yet; the engine never overwrites an existing local row (see SyncEngine._put).
final specAttachment = EntitySpec(
  'attachment',
  'attachments',
  (r) => {'ownerType': r['ownerType'], 'ownerId': r['ownerId'], 'mime': r['mime'], 'size': r['size'], 'sha256': r['sha256']},
  (id, d) {
    final type = jStr(d['ownerType']), mime = jStr(d['mime']), sha = jStr(d['sha256']);
    if ((type != 'expense' && type != 'income') || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha) || !mime.startsWith('image/')) return null;
    return {
      'id': id,
      'ownerType': type,
      'ownerId': jStr(d['ownerId']),
      'localPath': '',
      'mime': mime,
      'size': jInt(d['size']),
      'sha256': sha,
      'uploadState': 'uploaded',
      'downloaded': 0,
      'createdAt': _ts(d['createdAt']),
    };
  },
);

final allSpecs = <EntitySpec>[
  specAccount,
  specCategory,
  specPaymentMethod,
  specExpense,
  specIncome,
  specTransfer,
  specBudget,
  specGoal,
  specAttachment, // last: its owner (expense/income) arrives first
];

final specsByEntity = {for (final s in allSpecs) s.entity: s};
