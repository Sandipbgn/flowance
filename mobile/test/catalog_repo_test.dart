import 'dart:io';
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/local/local_account_repository.dart';
import 'package:flowance/core/local/local_catalog_repository.dart';
import 'package:flowance/core/local/local_expense_repository.dart';
import 'package:flowance/core/repositories/catalog_repository.dart';
import 'package:flowance/core/sync/outbox.dart';
import 'package:flowance/core/sync/sync_engine.dart';
import 'package:flowance/models/catalog_models.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'support/fake_sync_server.dart';

void main() {
  sqfliteFfiInit();
  late LocalCategoryRepository cats;
  late LocalAccountRepository accounts;

  Future<Database> openMem() => databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
      options: OpenDatabaseOptions(
          version: DBProvider.schemaVersion, onCreate: DBProvider.onCreate, onUpgrade: DBProvider.onUpgrade, singleInstance: false));

  setUp(() async {
    DBProvider.opener = openMem;
    await DBProvider().close();
    cats = LocalCategoryRepository();
    accounts = LocalAccountRepository();
  });
  tearDown(() => DBProvider().close());

  Future<Database> db() => DBProvider().database;
  Future<List<OutboxOp>> outbox() async => ((await (await db()).query('outbox', orderBy: 'seq'))).map(OutboxOp.fromRow).toList();
  Future<void> initialSyncDone() async => (await db()).insert('sync_state', {'key': 'initialSyncDone', 'value': '1'});
  List<String> names(List<Category> l) => [for (final c in l) c.name];

  group('default categories', () {
    test('nothing is created before the first full pull', () async {
      expect(await cats.getCategories(type: 'expense'), isEmpty);
      expect(await outbox(), isEmpty);
    });

    test('materialised once, in the documented order, with deterministic ids, synced as creates; idempotent', () async {
      await initialSyncDone();
      final exp = await cats.getCategories(type: 'expense');
      expect(names(exp), kDefaultExpenseCategories);
      expect(names(await cats.getCategories(type: 'income')), kDefaultIncomeCategories);
      expect(exp.first.id, defaultCategoryId('expense', 'food'));
      expect(exp.every(isDefaultCategory), isTrue);
      final ops = await outbox();
      expect(ops.length, kDefaultExpenseCategories.length + kDefaultIncomeCategories.length);
      expect(ops.first.payload, containsPair('sortOrder', 1));
      await cats.getCategories(); // again: nothing new
      expect((await outbox()).length, ops.length);
    });

    test('a default the user deleted never comes back', () async {
      await initialSyncDone();
      final food = (await cats.getCategories(type: 'expense')).first;
      expect(await cats.deleteCategory(food.id), isTrue);
      expect(names(await cats.getCategories(type: 'expense')), isNot(contains('food')));
    });

    test('rows that arrived from another device (same ids) are not duplicated or re-created', () async {
      final d = await db();
      for (final (i, n) in kDefaultExpenseCategories.indexed) {
        await d.insert('categories', {'id': defaultCategoryId('expense', n), 'name': n, 'type': 'expense', 'sortOrder': i + 1, 'createdAt': '2025-01-01'});
      }
      await initialSyncDone();
      expect((await cats.getCategories(type: 'expense')).length, kDefaultExpenseCategories.length);
      expect(names(await cats.getCategories(type: 'income')), kDefaultIncomeCategories); // income was not there yet
      expect((await outbox()).every((o) => o.entityId != defaultCategoryId('expense', 'food')), isTrue);
    });

    test('a legacy custom row named like a default is respected (no NAME_TAKEN later)', () async {
      await (await db()).insert('categories', {'id': 'legacy', 'name': 'food', 'type': 'expense', 'createdAt': '2025-01-01'});
      await initialSyncDone();
      final exp = await cats.getCategories(type: 'expense');
      expect(exp.where((c) => c.name == 'food').single.id, 'legacy');
      expect(exp.first.id, 'legacy'); // sortOrder 0 (never ordered) sorts first
    });
  });

  group('order', () {
    test('new categories go last; reorder persists, syncs only moved rows, and unordered legacy rows still sort by name', () async {
      await initialSyncDone();
      final pets = await cats.createCategory('Pets', 'expense');
      expect(pets.sortOrder, kDefaultExpenseCategories.length + 1);
      var list = await cats.getCategories(type: 'expense');
      expect(list.last.name, 'pets');

      await (await db()).delete('outbox');
      final ids = [for (final c in list) c.id];
      ids.insert(0, ids.removeLast()); // pets first
      await cats.reorderCategories('expense', ids);
      list = await cats.getCategories(type: 'expense');
      expect(list.first.name, 'pets');
      expect([for (final c in list) c.sortOrder], [for (var i = 1; i <= list.length; i++) i]);
      final ops = await outbox();
      expect(ops.every((o) => o.op == 'update'), isTrue);
      expect(ops.length, list.length); // everything after pets shifted by one
      expect(ops.firstWhere((o) => o.entityId == pets.id).payload, containsPair('sortOrder', 1));
      await cats.reorderCategories('expense', ids); // same order again: no new ops
      expect((await outbox()).length, ops.length);
    });

    test('legacy rows without sortOrder keep working: A-Z', () async {
      final d = await db();
      for (final n in ['zoo', 'apple', 'mid']) {
        await d.insert('categories', {'id': n, 'name': n, 'type': 'expense', 'createdAt': '2025-01-01'});
      }
      expect(names(await cats.getCategories(type: 'expense')), ['apple', 'mid', 'zoo']);
    });
  });

  group('rename', () {
    test('allowed while unused, locked once a transaction uses the name, duplicates refused', () async {
      final pets = await cats.createCategory('pets', 'expense');
      await cats.createCategory('gym', 'expense');
      expect((await cats.renameCategory(pets.id, 'Animals'))?.name, 'animals');
      expect(() => cats.renameCategory(pets.id, 'GYM'), throwsA(isA<CategoryNameTakenException>()));
      final now = DateTime.now();
      await LocalExpenseRepository().createExpense(Expense(
          id: '', amount: 5, description: 'x', category: ExpenseCategory.other, customCategory: 'animals', date: now, createdAt: now, updatedAt: now));
      expect(() => cats.renameCategory(pets.id, 'creatures'), throwsA(isA<CategoryInUseException>()));
    });
  });

  group('Cash account', () {
    test('not before the first full pull; then once, with the shared id, queued for sync', () async {
      expect(await accounts.getAccounts(), isEmpty);
      await initialSyncDone();
      final a = await accounts.getAccounts();
      expect(a.single.name, 'Cash');
      expect(a.single.id, kCashAccountId);
      expect((await outbox()).where((o) => o.entity == 'account').single.op, 'create');
      await accounts.getAccounts();
      expect((await outbox()).where((o) => o.entity == 'account').length, 1);
    });

    test('an existing account called cash (e.g. pulled from the server) is respected; a deleted Cash is not recreated', () async {
      await (await db()).insert('accounts', {'id': 'srv', 'name': 'cash', 'type': 'cash', 'openingBalance': 0, 'archived': 0, 'createdAt': 'x', 'updatedAt': 'x'});
      await initialSyncDone();
      expect((await accounts.getAccounts()).map((a) => a.id), ['srv']);
      await accounts.deleteAccount('srv');
      expect(await accounts.getAccounts(), isEmpty);
    });
  });

  test('schema v5 -> v6 keeps old categories (sortOrder 0)', () async {
    final dir = await Directory.systemTemp.createTemp('flowance_v6');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'a.db');
    var old = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(version: 5, onCreate: (d, v) async {
          await d.execute('CREATE TABLE categories (id TEXT PRIMARY KEY, name TEXT NOT NULL, type TEXT NOT NULL, createdAt TEXT NOT NULL)');
          await d.insert('categories', {'id': 'a', 'name': 'pets', 'type': 'expense', 'createdAt': '2025-01-01'});
        }));
    await old.close();
    final up = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(version: 6, onUpgrade: DBProvider.onUpgrade));
    final rows = await up.query('categories');
    expect(rows.single['sortOrder'], 0);
    await up.close();
  });

  test('sortOrder round-trips through sync (push, then another device pulls it)', () async {
    await initialSyncDone();
    final server = FakeSyncServer();
    final engine = SyncEngine(db: DBProvider(), transport: server, isAuthenticated: () => true, observeLifecycle: false);
    addTearDown(engine.stop);
    final pets = await cats.createCategory('pets', 'expense');
    await engine.syncNow();
    expect(server.rows['category/${pets.id}']!.data['sortOrder'], pets.sortOrder);
    server.put('category', 'other-dev', {'name': 'cafe', 'type': 'expense', 'sortOrder': 99}); // old client: no field -> 0
    server.put('category', 'old-dev', {'name': 'misc', 'type': 'expense'});
    await engine.syncNow();
    final list = await cats.getCategories(type: 'expense');
    expect(list.firstWhere((c) => c.id == 'other-dev').sortOrder, 99);
    expect(list.firstWhere((c) => c.id == 'old-dev').sortOrder, 0);
  });
}
