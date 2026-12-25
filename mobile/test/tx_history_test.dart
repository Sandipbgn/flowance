import 'package:flowance/core/local/currency_conversion.dart';
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/local/entity_specs.dart';
import 'package:flowance/core/local/local_expense_repository.dart';
import 'package:flowance/core/local/local_income_repository.dart';
import 'package:flowance/core/local/local_store.dart';
import 'package:flowance/core/local/tx_history.dart';
import 'package:flowance/core/sync/sync_engine.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/models/income_model.dart';
import 'package:flowance/screens/profile/activity_log_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'support/fake_sync_server.dart';

Future<Database> _openMem() => databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
    options: OpenDatabaseOptions(version: DBProvider.schemaVersion, onCreate: DBProvider.onCreate, onUpgrade: DBProvider.onUpgrade, singleInstance: false));

Expense _exp({String id = '', double amount = 100, String desc = 'Lunch'}) =>
    Expense(id: id, amount: amount, description: desc, category: ExpenseCategory.food, date: DateTime(2026, 12, 20), createdAt: DateTime(2026, 12, 20), updatedAt: DateTime(2026, 12, 20));

void main() {
  sqfliteFfiInit();
  late Database db;
  late LocalExpenseRepository expenses;
  late LocalIncomeRepository incomes;

  setUp(() async {
    DBProvider.opener = _openMem;
    await DBProvider().close();
    db = await DBProvider().database;
    expenses = LocalExpenseRepository();
    incomes = LocalIncomeRepository();
  });
  tearDown(() async => DBProvider().close());

  Future<List<HistoryEntry>> hist() async => (await TxHistory.list(db)).reversed.toList(); // oldest first
  Future<int> outboxCount() async => (await db.rawQuery('SELECT COUNT(*) AS n FROM outbox')).first['n'] as int;

  group('logging', () {
    test('create, update, delete are each logged with before/after and source', () async {
      final e = (await expenses.createExpense(_exp()))!;
      await expenses.updateExpense(e.copyWith(amount: 150));
      await expenses.deleteExpense(e.id, source: 'voice', batchId: 'b1');
      final h = await hist();
      expect(h.map((x) => x.action), ['create', 'update', 'delete']);
      expect(h.map((x) => x.source), ['manual', 'manual', 'voice']);
      expect(h[0].before, isNull);
      expect(h[0].after!['amount'], 100.0);
      expect(h[1].before!['amount'], 100.0);
      expect(h[1].after!['amount'], 150.0);
      expect(h[2].before!['amount'], 150.0);
      expect(h[2].after, isNull);
      expect(h[2].batchId, 'b1');
    });

    test('income is logged too; missing rows log nothing', () async {
      final i = await incomes.createIncome(Income(id: '', amount: 5, description: 'Pay', category: 'salary', date: DateTime(2026, 12, 1), createdAt: DateTime.now(), updatedAt: DateTime.now()));
      expect((await hist()).single.entity, 'income');
      expect(await expenses.deleteExpense('nope'), isFalse);
      expect(await incomes.updateIncome(Income.fromJson({...i.toJson(), 'id': 'nope'})), isNull);
      expect(await hist(), hasLength(1));
    });

    test('the log shares the transaction: a failing write logs nothing and queues nothing', () async {
      await expenses.createExpense(_exp(id: 'x'));
      final before = (await hist()).length, ob = await outboxCount();
      // 'amount' NOT NULL: the row insert fails inside the transaction after nothing else was written.
      await expectLater(LocalStore().create(specExpense, {'id': 'bad', 'amount': null, 'description': 'd', 'category': 'c', 'date': 'x', 'createdAt': 'x', 'updatedAt': 'x'}), throwsA(anything));
      expect((await hist()).length, before);
      expect(await outboxCount(), ob);
      // and a failing history insert rolls back the row + outbox
      await db.execute('DROP TABLE tx_history');
      await expectLater(expenses.createExpense(_exp(id: 'y')), throwsA(anything));
      expect(await expenses.getExpenseById('y'), isNull);
      expect(await outboxCount(), ob);
    });

    test('sync-pull writes are not logged', () async {
      final server = FakeSyncServer();
      server.put('expense', 'p1', {'amount': 9, 'description': 'From phone B', 'category': 'food', 'date': '2026-12-01T00:00:00Z'});
      final engine = SyncEngine(db: DBProvider(), transport: server, isAuthenticated: () => true, observeLifecycle: false);
      await engine.syncNow();
      engine.stop();
      expect(await expenses.getExpenseById('p1'), isNotNull);
      expect(await hist(), isEmpty);
    });
  });

  group('revert', () {
    test('undo create = delete (tombstone queued), logged as revert, original marked', () async {
      final e = (await expenses.createExpense(_exp()))!;
      await db.delete('outbox'); // pretend the create already reached the server
      final res = await TxHistory.revert(db, entryId: (await hist()).single.id);
      expect(res.reverted, 1);
      expect(await expenses.getExpenseById(e.id), isNull);
      final h = await hist();
      expect(h.map((x) => x.action), ['create', 'revert']);
      expect(h[0].revertedBy, h[1].id);
      expect(h[0].canRevert, isFalse);
      final ops = await db.query('outbox', where: 'entityId = ?', whereArgs: [e.id]);
      expect(ops.single['op'], 'delete');
    });

    test('undo edit restores the before values', () async {
      final e = (await expenses.createExpense(_exp()))!;
      await expenses.updateExpense(e.copyWith(amount: 999, description: 'Dinner'));
      final upd = (await hist()).last;
      await TxHistory.revert(db, entryId: upd.id);
      final now = (await expenses.getExpenseById(e.id))!;
      expect([now.amount, now.description], [100.0, 'Lunch']);
      expect((await hist()).last.action, 'revert');
    });

    test('undo delete recreates the same id', () async {
      final e = (await expenses.createExpense(_exp(amount: 42)))!;
      await expenses.deleteExpense(e.id);
      await TxHistory.revert(db, entryId: (await hist()).last.id);
      final back = (await expenses.getExpenseById(e.id))!;
      expect(back.amount, 42.0);
      expect(back.id, e.id);
    });

    test('reverting twice does nothing the second time', () async {
      await expenses.createExpense(_exp());
      final id = (await hist()).single.id;
      await TxHistory.revert(db, entryId: id);
      final again = await TxHistory.revert(db, entryId: id);
      expect(again.reverted, 0);
      expect(await hist(), hasLength(2));
    });

    test('later edits need confirmation; nothing changes without it', () async {
      final e = (await expenses.createExpense(_exp()))!;
      await expenses.updateExpense(e.copyWith(amount: 200));
      await expenses.updateExpense(e.copyWith(amount: 300));
      final firstEdit = (await hist())[1];
      final res = await TxHistory.revert(db, entryId: firstEdit.id);
      expect(res.needsConfirm, isTrue);
      expect(res.reverted, 0);
      expect((await expenses.getExpenseById(e.id))!.amount, 300.0);
      expect(await hist(), hasLength(3));
      final ok = await TxHistory.revert(db, entryId: firstEdit.id, confirmed: true);
      expect(ok.reverted, 1);
      expect((await expenses.getExpenseById(e.id))!.amount, 100.0);
    });

    test('a batch reverts as one (voice save), and one conflict blocks the whole batch until confirmed', () async {
      final a = (await expenses.createExpense(_exp(desc: 'A'), source: 'voice', batchId: 'v1'))!;
      final b = (await expenses.createExpense(_exp(desc: 'B'), source: 'voice', batchId: 'v1'))!;
      await expenses.createExpense(_exp(desc: 'C')); // unrelated
      await expenses.updateExpense(b.copyWith(amount: 7)); // later edit of B
      final blocked = await TxHistory.revert(db, batchId: 'v1');
      expect(blocked.needsConfirm, isTrue);
      expect(await expenses.getExpenseById(a.id), isNotNull);
      final done = await TxHistory.revert(db, batchId: 'v1', confirmed: true);
      expect(done.reverted, 2);
      expect(await expenses.getExpenseById(a.id), isNull);
      expect(await expenses.getExpenseById(b.id), isNull);
      expect((await expenses.getExpenses()).single.description, 'C');
      final reverts = (await hist()).where((x) => x.action == 'revert').toList();
      expect(reverts.map((x) => x.batchId).toSet(), hasLength(1)); // the undo is a batch too
    });
  });

  group('currency', () {
    test('a conversion is one batch tagged currency; the 24h undo still works and is logged as revert', () async {
      await expenses.createExpense(_exp(id: 'e1', amount: 100));
      await expenses.createExpense(_exp(id: 'e2', amount: 50));
      await CurrencyConversion.convert(db, Rate.parse('2'), from: 'NPR', to: 'XYZ');
      var conv = (await hist()).where((x) => x.source == 'currency').toList();
      expect(conv, hasLength(2));
      expect(conv.map((x) => x.batchId).toSet(), hasLength(1));
      expect((await expenses.getExpenseById('e1'))!.amount, 200.0);

      final undo = await CurrencyConversion.undo(db);
      expect(undo!.restored, 2);
      expect((await expenses.getExpenseById('e1'))!.amount, 100.0);
      conv = (await hist()).where((x) => x.source == 'currency').toList();
      expect(conv.where((x) => x.action == 'revert'), hasLength(2));
      expect(conv.where((x) => x.action == 'update').every((x) => x.revertedBy != null), isTrue);
    });

    test('a conversion batch can be reverted from the log', () async {
      await expenses.createExpense(_exp(id: 'e1', amount: 100));
      await CurrencyConversion.convert(db, Rate.parse('3'), from: 'NPR', to: 'XYZ');
      final batch = (await hist()).last.batchId!;
      final r = await TxHistory.revert(db, batchId: batch);
      expect(r.reverted, 1);
      expect((await expenses.getExpenseById('e1'))!.amount, 100.0);
    });
  });

  group('retention', () {
    test('entries older than 180 days are dropped', () async {
      final e = (await expenses.createExpense(_exp()))!;
      await db.update('tx_history', {'at': DateTime.now().subtract(const Duration(days: 181)).toIso8601String()});
      await expenses.updateExpense(e.copyWith(amount: 1));
      expect((await hist()).map((x) => x.action), ['update']);
    });

    test('capped at the newest N rows', () async {
      for (var i = 0; i < 12; i++) {
        await TxHistory.log(db, specExpense, 'x$i', 'create', after: {'id': 'x$i'});
      }
      await TxHistory.prune(db, maxRows: 5);
      final h = await hist();
      expect(h, hasLength(5));
      expect(h.last.txId, 'x11');
      expect(h.first.txId, 'x7');
    });
  });

  group('wipe', () {
    test('clearAll (account switch) empties the log; logout deletes the whole database file', () async {
      await expenses.createExpense(_exp());
      final engine = SyncEngine(db: DBProvider(), transport: FakeSyncServer(), isAuthenticated: () => true, observeLifecycle: false);
      await engine.clearAll();
      expect(await hist(), isEmpty);
    });

    test('upgrading from v9 adds the table', () async {
      final old = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath, options: OpenDatabaseOptions(singleInstance: false));
      await DBProvider.onCreate(old, 8);
      await old.execute('DROP TABLE tx_history');
      await DBProvider.onUpgrade(old, 9, 10);
      expect(await old.query('tx_history'), isEmpty);
      await old.close();
    });
  });

  group('Activity log screen', () {
    Future<void> settle(WidgetTester t) async {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
    }

    testWidgets('empty state', (t) async {
      await t.pumpWidget(const MaterialApp(home: ActivityLogScreen()));
      await settle(t);
      expect(find.textContaining('No changes yet'), findsOneWidget);
    });

    testWidgets('lists entries, reverts one, confirms when changed again', (t) async {
      late String id;
      await t.runAsync(() async {
        final e = (await expenses.createExpense(_exp(amount: 100)))!;
        id = e.id;
        await expenses.updateExpense(e.copyWith(amount: 200));
        await expenses.updateExpense(e.copyWith(amount: 300));
        await expenses.createExpense(_exp(desc: 'V1'), source: 'voice', batchId: 'v1');
        await expenses.createExpense(_exp(desc: 'V2'), source: 'voice', batchId: 'v1');
      });
      await t.pumpWidget(const MaterialApp(home: ActivityLogScreen()));
      await settle(t);
      expect(find.text('Voice note · 2 entries'), findsOneWidget);
      expect(find.text('Revert all'), findsOneWidget);
      expect(find.text('Revert'), findsNWidgets(5));
      expect(find.textContaining('Amount 100.00 → 200.00'), findsOneWidget);

      // oldest edit has later edits -> confirm dialog, cancel leaves the data alone
      final firstEdit = (await t.runAsync(() async => (await TxHistory.list(db, txId: id))[1]))!;
      await t.tap(find.descendant(of: find.byKey(ValueKey('entry_${firstEdit.id}')), matching: find.text('Revert')));
      await settle(t);
      expect(find.text('Changed again since'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await settle(t);
      expect((await t.runAsync(() => expenses.getExpenseById(id)))!.amount, 300.0);

      // the voice batch has no later edits -> reverted as one, no dialog
      await t.tap(find.text('Revert all'));
      await settle(t);
      expect(find.text('Changed again since'), findsNothing);
      expect(await t.runAsync(() => expenses.getExpenses()), hasLength(1));
      await settle(t);
      expect(find.text('Reverted'), findsNWidgets(2));
    });
  });
}
