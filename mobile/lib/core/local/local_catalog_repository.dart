import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../models/catalog_models.dart';
import '../repositories/catalog_repository.dart';
import 'db_provider.dart';
import 'entity_specs.dart';
import '../sync/outbox.dart';
import 'local_store.dart';

class LocalCategoryRepository implements CategoryRepository {
  final DBProvider dbProvider;
  final LocalStore _store;
  LocalCategoryRepository({DBProvider? provider})
      : dbProvider = provider ?? DBProvider(),
        _store = LocalStore(provider);

  /// Materialises the defaults as rows once, after the first full pull (so a second device first receives what
  /// the first one did). Idempotent: see phase4-add-form.md 2b.
  Future<void> ensureDefaults() async {
    final db = await dbProvider.database;
    var added = false;
    await db.transaction((t) async {
      final st = {for (final r in await t.query('sync_state', where: "key IN ('initialSyncDone', 'defaultCategoriesSeeded')")) r['key']: r['value']};
      if (st['initialSyncDone'] != '1' || st['defaultCategoriesSeeded'] == '1') return;
      final now = DateTime.now().toIso8601String();
      for (final type in const ['expense', 'income']) {
        final rows = await t.query('categories', where: 'type = ?', whereArgs: [type]);
        final names = {for (final r in rows) '${r['name']}'.toLowerCase()};
        final defaults = defaultCategoryNames(type);
        if (rows.any((r) => defaults.any((n) => defaultCategoryId(type, n) == r['id']))) continue; // already done elsewhere
        for (var i = 0; i < defaults.length; i++) {
          if (names.contains(defaults[i])) continue;
          final row = {'id': defaultCategoryId(type, defaults[i]), 'name': defaults[i], 'type': type, 'sortOrder': i + 1, 'createdAt': now};
          await t.insert('categories', row, conflictAlgorithm: ConflictAlgorithm.ignore);
          await Outbox.append(t, entity: specCategory.entity, id: row['id'] as String, op: 'create', payload: specCategory.toData(row));
          added = true;
        }
      }
      await t.insert('sync_state', {'key': 'defaultCategoriesSeeded', 'value': '1'}, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    if (added) Outbox.notifyChanged();
  }

  @override
  Future<Category> createCategory(String name, String type) async {
    final n = name.trim().toLowerCase(); // the server stores (and matches) names lower-cased
    final existing = await getCategories(type: type);
    for (final c in existing) {
      if (c.name.toLowerCase() == n) return c;
    }
    final last = existing.fold<int>(0, (m, c) => c.sortOrder > m ? c.sortOrder : m);
    final c = Category(id: const Uuid().v4(), name: n, type: type, sortOrder: last + 1, createdAt: DateTime.now());
    await _store.create(specCategory, {'id': c.id, 'name': n, 'type': type, 'sortOrder': c.sortOrder, 'createdAt': c.createdAt.toIso8601String()});
    return c;
  }

  @override
  Future<List<Category>> getCategories({String? type}) async {
    try {
      await ensureDefaults();
    } catch (_) {/* the list below still works, the defaults are just not rows yet */}
    final rows = await (await dbProvider.database)
        .query('categories', where: type == null ? null : 'type = ?', whereArgs: type == null ? null : [type], orderBy: 'type, sortOrder, name COLLATE NOCASE');
    return rows.map(Category.fromJson).toList();
  }

  @override
  Future<bool> deleteCategory(String id) => _store.remove(specCategory, id);

  @override
  Future<Category?> renameCategory(String id, String name) async {
    final n = name.trim().toLowerCase();
    final db = await dbProvider.database;
    final rows = await db.query('categories', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    final cur = Category.fromJson(rows.first);
    if (cur.name == n) return cur;
    if ((await db.query('categories', where: 'type = ? AND lower(name) = ? AND id != ?', whereArgs: [cur.type, n, id])).isNotEmpty) {
      throw const CategoryNameTakenException();
    }
    for (final t in const ['expenses', 'income', 'budgets']) {
      if ((await db.query(t, columns: ['id'], where: 'category = ?', whereArgs: [cur.name], limit: 1)).isNotEmpty) throw const CategoryInUseException();
    }
    if (!await _store.update(specCategory, id, {'name': n})) return null;
    return Category.fromJson((await db.query('categories', where: 'id = ?', whereArgs: [id])).first);
  }

  @override
  Future<void> reorderCategories(String type, List<String> orderedIds) async {
    final db = await dbProvider.database;
    var changed = false;
    await db.transaction((t) async {
      final rows = await t.query('categories', where: 'type = ?', whereArgs: [type], orderBy: 'sortOrder, name COLLATE NOCASE');
      final byId = {for (final r in rows) r['id'] as String: r};
      final ids = [...orderedIds.where(byId.containsKey).toSet(), ...byId.keys.where((k) => !orderedIds.contains(k))];
      for (var i = 0; i < ids.length; i++) {
        if (byId[ids[i]]!['sortOrder'] == i + 1) continue;
        await t.update('categories', {'sortOrder': i + 1}, where: 'id = ?', whereArgs: [ids[i]]);
        final row = (await t.query('categories', where: 'id = ?', whereArgs: [ids[i]])).first;
        await Outbox.append(t, entity: specCategory.entity, id: ids[i], op: 'update', payload: specCategory.toData(row));
        changed = true;
      }
    });
    if (changed) Outbox.notifyChanged();
  }
}

class LocalPaymentMethodRepository implements PaymentMethodRepository {
  final DBProvider dbProvider;
  final LocalStore _store;
  LocalPaymentMethodRepository({DBProvider? provider})
      : dbProvider = provider ?? DBProvider(),
        _store = LocalStore(provider);

  @override
  Future<PaymentMethod> createPaymentMethod(String name) async {
    final n = name.trim().toLowerCase(); // the server stores (and matches) names lower-cased
    for (final m in await getPaymentMethods()) {
      if (m.name.toLowerCase() == n.toLowerCase()) return m;
    }
    final m = PaymentMethod(id: const Uuid().v4(), name: n, createdAt: DateTime.now());
    await _store.create(specPaymentMethod, {'id': m.id, 'name': n, 'createdAt': m.createdAt.toIso8601String()});
    return m;
  }

  @override
  Future<List<PaymentMethod>> getPaymentMethods() async {
    final rows = await (await dbProvider.database).query('payment_methods', orderBy: 'name COLLATE NOCASE');
    return rows.map(PaymentMethod.fromJson).toList();
  }

  @override
  Future<bool> deletePaymentMethod(String id) => _store.remove(specPaymentMethod, id);
}
