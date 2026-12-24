import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../models/account_model.dart';
import '../../models/catalog_models.dart' show kCashAccountId;
import '../repositories/account_repository.dart';
import 'db_provider.dart';
import 'entity_specs.dart';
import '../sync/outbox.dart';
import 'local_store.dart';

class LocalAccountRepository implements AccountRepository {
  final DBProvider dbProvider;
  final LocalStore _store;
  LocalAccountRepository({DBProvider? provider})
      : dbProvider = provider ?? DBProvider(),
        _store = LocalStore(provider);

  static const _select = '''
    SELECT a.*, a.openingBalance
      + COALESCE((SELECT SUM(amount) FROM income WHERE accountId = a.id), 0)
      - COALESCE((SELECT SUM(amount) FROM expenses WHERE accountId = a.id), 0)
      + COALESCE((SELECT SUM(amount) FROM transfers WHERE toAccountId = a.id), 0)
      - COALESCE((SELECT SUM(amount) FROM transfers WHERE fromAccountId = a.id), 0) AS balance
    FROM accounts a''';

  Account _from(Map<String, Object?> r) => Account(
        id: r['id'] as String,
        name: r['name'] as String,
        type: parseAccountType(r['type']),
        openingBalance: (r['openingBalance'] as num).toDouble(),
        balance: double.parse((r['balance'] as num).toStringAsFixed(2)),
        archived: r['archived'] == 1,
      );

  @override
  Future<Account> createAccount({required String name, AccountType type = AccountType.other, double openingBalance = 0}) async {
    final id = const Uuid().v4();
    final now = DateTime.now().toIso8601String();
    await _store.create(specAccount, {
      'id': id,
      'name': name.trim(),
      'type': type.name,
      'openingBalance': openingBalance,
      'archived': 0,
      'createdAt': now,
      'updatedAt': now,
    });
    return Account(id: id, name: name.trim(), type: type, openingBalance: openingBalance, balance: openingBalance);
  }

  /// Every user starts with a Cash account. Created once, after the first full pull (an existing server "Cash"
  /// has arrived by then and is respected), with an id that is the same on every device. See phase4-add-form.md.
  Future<void> ensureCash() async {
    final db = await dbProvider.database;
    var added = false;
    await db.transaction((t) async {
      final st = {for (final r in await t.query('sync_state', where: "key IN ('initialSyncDone', 'cashAccountSeeded')")) r['key']: r['value']};
      if (st['initialSyncDone'] != '1' || st['cashAccountSeeded'] == '1') return;
      final has = await t.query('accounts', columns: ['id'], where: 'id = ? OR lower(name) = ?', whereArgs: [kCashAccountId, 'cash'], limit: 1);
      if (has.isEmpty) {
        final now = DateTime.now().toIso8601String();
        final row = {'id': kCashAccountId, 'name': 'Cash', 'type': 'cash', 'openingBalance': 0.0, 'archived': 0, 'createdAt': now, 'updatedAt': now};
        await t.insert('accounts', row);
        await Outbox.append(t, entity: specAccount.entity, id: kCashAccountId, op: 'create', payload: specAccount.toData(row));
        added = true;
      }
      await t.insert('sync_state', {'key': 'cashAccountSeeded', 'value': '1'}, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    if (added) Outbox.notifyChanged();
  }

  @override
  Future<List<Account>> getAccounts() async {
    try {
      await ensureCash();
    } catch (_) {/* the list still works without the seed */}
    final rows = await (await dbProvider.database).rawQuery('$_select ORDER BY a.createdAt, a.name');
    return rows.map(_from).toList();
  }

  @override
  Future<Account?> getAccountById(String id) async {
    final rows = await (await dbProvider.database).rawQuery('$_select WHERE a.id = ?', [id]);
    return rows.isEmpty ? null : _from(rows.first);
  }

  @override
  Future<Account?> updateAccount(String id, {String? name, AccountType? type, double? openingBalance, bool? archived}) async {
    final ok = await _store.update(specAccount, id, {
      if (name != null) 'name': name.trim(),
      if (type != null) 'type': type.name,
      if (openingBalance != null) 'openingBalance': openingBalance,
      if (archived != null) 'archived': archived ? 1 : 0,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    return ok ? getAccountById(id) : null;
  }

  @override
  Future<bool> deleteAccount(String id) async {
    final db = await dbProvider.database;
    for (final q in [
      'SELECT 1 FROM expenses WHERE accountId = ? LIMIT 1',
      'SELECT 1 FROM income WHERE accountId = ? LIMIT 1',
    ]) {
      if ((await db.rawQuery(q, [id])).isNotEmpty) return false;
    }
    if ((await db.rawQuery('SELECT 1 FROM transfers WHERE fromAccountId = ? OR toAccountId = ? LIMIT 1', [id, id])).isNotEmpty) return false;
    return _store.remove(specAccount, id);
  }
}
