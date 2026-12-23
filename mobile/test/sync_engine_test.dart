import 'dart:async';
import 'dart:io';
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/local/local_account_repository.dart';
import 'package:flowance/core/local/local_expense_repository.dart';
import 'package:flowance/core/local/local_income_repository.dart';
import 'package:flowance/core/local/local_transfer_repository.dart';
import 'package:flowance/core/services/secure_http.dart';
import 'package:flowance/core/sync/connectivity.dart';
import 'package:flowance/core/sync/outbox.dart';
import 'package:flowance/core/sync/sync_engine.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/models/income_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'support/fake_sync_server.dart';

class _Conn implements ConnectivityHint {
  final c = StreamController<bool>.broadcast();
  @override
  Stream<bool> get onlineChanges => c.stream;
}

OutboxOp _op(String op, {int attempts = 0, String status = 'pending'}) =>
    OutboxOp(opId: 'o', entity: 'expense', entityId: 'e', op: op, attempts: attempts, status: status);

Future<void> until(bool Function() ok) async {
  for (var i = 0; i < 300 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(ok(), isTrue, reason: 'condition not reached in time');
}

void main() {
  sqfliteFfiInit();

  late FakeSyncServer server;
  late SyncEngine engine;
  late bool authed;
  late LocalExpenseRepository expenses;
  late LocalIncomeRepository incomes;
  late LocalAccountRepository accounts;

  Future<Database> openMem() => databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
      options: OpenDatabaseOptions(
          version: DBProvider.schemaVersion,
          onCreate: DBProvider.onCreate,
          onUpgrade: DBProvider.onUpgrade,
          singleInstance: false));

  SyncEngine makeEngine({Duration debounce = const Duration(seconds: 2), Duration backoffBase = const Duration(seconds: 5), ConnectivityHint? conn}) =>
      SyncEngine(
          db: DBProvider(),
          transport: server,
          isAuthenticated: () => authed,
          debounce: debounce,
          backoffBase: backoffBase,
          connectivity: conn,
          observeLifecycle: false);

  setUp(() async {
    DBProvider.opener = openMem;
    await DBProvider().close();
    server = FakeSyncServer();
    authed = true;
    engine = makeEngine();
    expenses = LocalExpenseRepository();
    incomes = LocalIncomeRepository();
    accounts = LocalAccountRepository();
  });

  tearDown(() async {
    engine.stop();
    await DBProvider().close();
  });

  Future<List<Map<String, Object?>>> q(String sql) async => (await DBProvider().database).rawQuery(sql);
  Future<List<OutboxOp>> outbox() async => (await q('SELECT * FROM outbox ORDER BY seq')).map(OutboxOp.fromRow).toList();
  Future<String?> state(String k) async {
    final r = await q("SELECT value FROM sync_state WHERE key = '$k'");
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  Expense exp({String id = '', double amount = 10, String? accountId}) => Expense(
      id: id,
      amount: amount,
      description: 'lunch',
      category: ExpenseCategory.food,
      date: DateTime(2025, 3, 1),
      accountId: accountId,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now());

  Income inc({String id = '', double amount = 100}) => Income(
      id: id,
      amount: amount,
      description: 'pay',
      category: 'Salary',
      date: DateTime(2025, 3, 1),
      createdAt: DateTime.now(),
      updatedAt: DateTime.now());

  group('coalesce (pure, D14)', () {
    test('rules', () {
      expect(coalesce(null, 'create').kind, CoalesceKind.append);
      expect(coalesce(_op('create'), 'update').kind, CoalesceKind.mergeIntoPrev);
      expect(coalesce(_op('create'), 'delete').kind, CoalesceKind.dropBoth);
      expect(coalesce(_op('update'), 'update').kind, CoalesceKind.dropPrevThenAppend);
      expect(coalesce(_op('update'), 'delete').kind, CoalesceKind.dropPrevThenAppend);
      expect(coalesce(_op('delete'), 'create').kind, CoalesceKind.append);
    });
    test('an op that may already be on the server is never touched', () {
      expect(coalesce(_op('create', attempts: 1), 'update').kind, CoalesceKind.append);
      expect(coalesce(_op('create', attempts: 1), 'delete').kind, CoalesceKind.append);
      expect(coalesce(_op('update', attempts: 2), 'update').kind, CoalesceKind.append);
    });
    test('a rejected op (never applied) can be edited or dropped', () {
      expect(coalesce(_op('create', attempts: 1, status: 'failed'), 'update').kind, CoalesceKind.mergeIntoPrev);
      expect(coalesce(_op('create', attempts: 1, status: 'failed'), 'delete').kind, CoalesceKind.dropBoth);
    });
    test('backoff grows, is capped, honours Retry-After', () {
      Duration d(int n, {Duration? ra, double r = 0.5}) => backoffDelay(n, retryAfter: ra, random: r);
      expect(d(1), const Duration(seconds: 5));
      expect(d(2), const Duration(seconds: 10));
      expect(d(30), const Duration(minutes: 15));
      expect(d(1, r: 0), const Duration(milliseconds: 3750));
      expect(d(1, r: 1), const Duration(milliseconds: 6250));
      expect(d(1, ra: const Duration(minutes: 2)), const Duration(minutes: 2));
    });
  });

  group('repositories write row + outbox together', () {
    test('create, edit, edit while create pending → one create with latest data', () async {
      final e = (await expenses.createExpense(exp()))!;
      await expenses.updateExpense(e.copyWith(amount: 20));
      await expenses.updateExpense(e.copyWith(amount: 30));
      final ops = await outbox();
      expect(ops, hasLength(1));
      expect(ops.single.op, 'create');
      expect(ops.single.payload!['amount'], 30);
      expect((await expenses.getExpenseById(e.id))!.amount, 30);
    });

    test('create + delete → nothing queued, row gone', () async {
      final e = (await expenses.createExpense(exp()))!;
      expect(await expenses.deleteExpense(e.id), isTrue);
      expect(await outbox(), isEmpty);
      expect(await expenses.getExpenseById(e.id), isNull);
    });

    test('update + update → last; update + delete → delete', () async {
      final e = (await expenses.createExpense(exp()))!;
      await engine.syncNow();
      await expenses.updateExpense(e.copyWith(amount: 1));
      await expenses.updateExpense(e.copyWith(amount: 2));
      var ops = await outbox();
      expect(ops.map((o) => o.op), ['update']);
      expect(ops.single.payload!['amount'], 2);
      await expenses.deleteExpense(e.id);
      ops = await outbox();
      expect(ops.map((o) => o.op), ['delete']);
    });

    test('balances are computed locally; account with history cannot be deleted', () async {
      final a = await accounts.createAccount(name: 'Cash', type: AccountType.cash, openingBalance: 100);
      final b = await accounts.createAccount(name: 'Bank', openingBalance: 0);
      await incomes.createIncome(Income.fromJson({...inc().toJson(), 'accountId': a.id}));
      await expenses.createExpense(exp(amount: 30, accountId: a.id));
      await LocalTransferRepository().createTransfer(fromAccountId: a.id, toAccountId: b.id, amount: 50, date: DateTime(2025, 3, 2));
      final list = await accounts.getAccounts();
      expect(list.firstWhere((x) => x.id == a.id).balance, 120); // 100 + 100 - 30 - 50
      expect(list.firstWhere((x) => x.id == b.id).balance, 50);
      expect(await accounts.deleteAccount(a.id), isFalse);
      expect(await accounts.deleteAccount((await accounts.createAccount(name: 'Tmp')).id), isTrue);
    });
  });

  group('push', () {
    test('happy path: FIFO, outbox cleared, status idle, record written back', () async {
      final a = await accounts.createAccount(name: 'Cash', type: AccountType.cash);
      await expenses.createExpense(exp(accountId: a.id));
      await engine.syncNow();
      expect(server.pushLog.single.map((o) => o['entity']), ['account', 'expense']);
      expect(server.pushLog.single.first['op'], 'upsert');
      expect(await outbox(), isEmpty);
      final s = engine.status.value;
      expect([s.state, s.pending, s.failed, s.initialSyncDone], [SyncState.idle, 0, 0, true]);
      expect(s.lastSyncedAt, isNotNull);
    });

    test('>100 queued ops are sent in batches of at most 100', () async {
      for (var i = 0; i < 250; i++) {
        await incomes.createIncome(inc(amount: i + 1));
      }
      await engine.syncNow();
      expect(server.pushLog.map((b) => b.length), [100, 100, 50]);
      expect(server.rows.keys.where((k) => k.startsWith('income/')), hasLength(250));
      expect(await outbox(), isEmpty);
    });

    test('app killed mid-push: same opId is resent, no duplicate, later edit queued separately', () async {
      final e = (await expenses.createExpense(exp()))!;
      server.loseNextPushResponse = true;
      await engine.syncNow();
      expect(engine.status.value.state, SyncState.offline);
      var ops = await outbox();
      expect([ops.length, ops.single.attempts], [1, 1]);
      final firstOpId = ops.single.opId;

      await expenses.updateExpense(e.copyWith(amount: 99)); // create may be applied already: must not be merged
      expect((await outbox()).map((o) => o.op), ['create', 'update']);

      await engine.syncNow();
      expect(server.pushLog[1].first['opId'], firstOpId);
      expect(await outbox(), isEmpty);
      expect(server.rows.keys.where((k) => k.startsWith('expense/')), hasLength(1));
      expect(server.rows['expense/${e.id}']!.data['amount'], 99);
      expect((await expenses.getExpenseById(e.id))!.amount, 99);
    });

    test('rejected parent then child: both failed with codes, queue keeps flowing', () async {
      server.rejectIf = (op) => op['entity'] == 'account' ? 'DUPLICATE_NAME' : null;
      final a = await accounts.createAccount(name: 'Cash');
      final e = (await expenses.createExpense(exp(accountId: a.id)))!;
      await incomes.createIncome(inc());
      await engine.syncNow();
      final failed = await engine.failedOps();
      expect(failed.map((o) => o.errorCode), ['DUPLICATE_NAME', 'UNKNOWN_ACCOUNT']);
      expect(engine.status.value.failed, 2);
      expect(engine.status.value.pending, 0);
      expect(server.rows.keys.where((k) => k.startsWith('income/')), hasLength(1));

      // user fixes the cause, then retries parent and child
      server.rejectIf = null;
      for (final f in failed) {
        await engine.retry(f.opId);
      }
      await engine.syncNow();
      expect(await outbox(), isEmpty);
      expect(server.rows.containsKey('expense/${e.id}'), isTrue);
    });

    test('discard of a failed create removes the local row (and the failed parent)', () async {
      server.rejectIf = (op) => 'NOPE';
      final e = (await expenses.createExpense(exp()))!;
      await engine.syncNow();
      final f = (await engine.failedOps()).single;
      await engine.discard(f.opId);
      expect(await outbox(), isEmpty);
      expect(await expenses.getExpenseById(e.id), isNull);
    });

    test('editing a failed op merges into it and requeues it', () async {
      server.rejectIf = (op) => 'NOPE';
      final e = (await expenses.createExpense(exp()))!;
      await engine.syncNow();
      expect(await engine.failedOps(), hasLength(1));
      server.rejectIf = null;
      await expenses.updateExpense(e.copyWith(amount: 77));
      final ops = await outbox();
      expect([ops.length, ops.single.status, ops.single.op], [1, 'pending', 'create']);
      await engine.syncNow();
      expect(server.rows['expense/${e.id}']!.data['amount'], 77);
    });

    test('discard of a failed update re-pulls the server version', () async {
      final e = (await expenses.createExpense(exp(amount: 10)))!;
      await engine.syncNow();
      server.rejectIf = (op) => 'INVALID';
      await expenses.updateExpense(e.copyWith(amount: 20));
      await engine.syncNow();
      expect((await expenses.getExpenseById(e.id))!.amount, 20);
      await engine.discard((await engine.failedOps()).single.opId);
      await engine.syncNow();
      expect((await expenses.getExpenseById(e.id))!.amount, 10);
      expect(await outbox(), isEmpty);
    });

    test('batch-level 4xx parks one op instead of spinning', () async {
      await incomes.createIncome(inc());
      await incomes.createIncome(inc());
      server.failNext = ApiException(413, 'too big');
      await engine.syncNow();
      expect((await engine.failedOps()).single.errorCode, 'HTTP_413');
      expect(server.rows.keys.where((k) => k.startsWith('income/')), hasLength(1)); // the other op went through
    });
  });

  group('failure handling', () {
    test('network error: offline, outbox kept; next syncNow succeeds', () async {
      await incomes.createIncome(inc());
      server.failNext = const SocketException('down');
      await engine.syncNow();
      expect(engine.status.value.state, SyncState.offline);
      expect(engine.status.value.pending, 1);
      await engine.syncNow();
      expect(engine.status.value.state, SyncState.idle);
      expect(await outbox(), isEmpty);
    });

    test('503 with Retry-After → offline; 401 → paused with outbox kept', () async {
      await incomes.createIncome(inc());
      server.failNext = ApiException(503, 'x', retryAfter: const Duration(seconds: 30));
      await engine.syncNow();
      expect(engine.status.value.state, SyncState.offline);
      server.failNext = ApiException(401, 'expired');
      await engine.syncNow();
      expect(engine.status.value.state, SyncState.paused);
      expect(engine.status.value.pending, 1);
      await engine.syncNow();
      expect(engine.status.value.state, SyncState.idle);
    });

    test('auto triggers respect backoff; connectivity regained clears it', () async {
      final conn = _Conn();
      engine = makeEngine(debounce: const Duration(milliseconds: 20), backoffBase: const Duration(hours: 1), conn: conn);
      server.failNext = const SocketException('down');
      engine.start();
      await until(() => engine.status.value.state == SyncState.offline);
      await incomes.createIncome(inc());
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(server.pushLog, isEmpty, reason: 'debounced trigger must wait for backoff');
      conn.c.add(true);
      await until(() => server.pushLog.isNotEmpty && engine.status.value.state == SyncState.idle);
      expect(await outbox(), isEmpty);
    });

    test('local write triggers a debounced sync', () async {
      engine = makeEngine(debounce: const Duration(milliseconds: 20));
      engine.start();
      await until(() => engine.status.value.lastSyncedAt != null);
      await incomes.createIncome(inc());
      await until(() => server.rows.keys.any((k) => k.startsWith('income/')));
    });

    test('two quick syncNow calls: one at a time, edit made during push is not lost', () async {
      server.pushGate = Completer();
      await incomes.createIncome(inc());
      final f1 = engine.syncNow();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await incomes.createIncome(inc(amount: 5)); // while the first push is in flight
      final f2 = engine.syncNow();
      server.pushGate!.complete();
      await Future.wait([f1, f2]);
      expect(server.maxInFlight, 1);
      expect(server.rows.keys.where((k) => k.startsWith('income/')), hasLength(2));
      expect(await outbox(), isEmpty);
    });

    test('logout during sync aborts and never writes into the next user\'s DB', () async {
      server.put('income', 'i1', {'amount': 1, 'description': 'x', 'category': 'c', 'date': '2025-01-01'});
      server.pullGate = Completer();
      final f = engine.syncNow();
      await until(() => server.inFlight == 1);
      authed = false;
      engine.stop();
      await DBProvider().close(); // what the logout wipe does
      server.pullGate!.complete();
      await f;
      final db = await DBProvider().database; // "next user": a fresh database
      expect(await db.query('income'), isEmpty);
      expect(await db.query('sync_state'), isEmpty);
      expect(engine.status.value.state, SyncState.idle);
    });

    test('clearAll wipes tables, outbox and cursor', () async {
      await expenses.createExpense(exp());
      await engine.syncNow();
      await incomes.createIncome(inc());
      await engine.clearAll();
      expect(await q('SELECT * FROM expenses'), isEmpty);
      expect(await outbox(), isEmpty);
      expect(await q('SELECT * FROM sync_state'), isEmpty);
    });
  });

  group('pull', () {
    test('pages of 500 until !hasMore, one cursor, unknown entities and unsupported budgets ignored', () async {
      for (var i = 0; i < 1200; i++) {
        server.put('income', 'i$i', {'amount': i + 1, 'description': 'd', 'category': 'c', 'date': '2025-01-01T00:00:00Z'});
      }
      server.put('widget', 'w', {'x': 1});
      server.put('budget', 'overall', {'amount': 5, 'category': null, 'startDate': '2025-01-01', 'endDate': '2025-03-31'});
      await engine.syncNow();
      expect(server.pullLog, [0, 500, 1000]);
      expect(await q('SELECT * FROM income'), hasLength(1200));
      expect(await q('SELECT * FROM budgets'), isEmpty);
      expect(await state('cursor'), '${server.rev}');
      expect(engine.status.value.initialSyncDone, isTrue);
      await engine.syncNow();
      expect(server.pullLog.last, server.rev); // incremental from the cursor
    });

    test('a second device converges: wipe + pull restores everything', () async {
      final a = await accounts.createAccount(name: 'Cash');
      await expenses.createExpense(exp(accountId: a.id, amount: 12.5));
      await engine.syncNow();
      await engine.clearAll();
      expect(engine.status.value.initialSyncDone, isFalse);
      await engine.syncNow();
      final e = (await expenses.getExpenses()).single;
      expect([e.amount, e.accountId], [12.5, a.id]);
      expect((await accounts.getAccounts()).single.name, 'Cash');
    });

    test('pull never overwrites a row with a queued (here: rejected) op', () async {
      final e = (await expenses.createExpense(exp(amount: 10)))!;
      await engine.syncNow();
      server.rejectIf = (op) => 'INVALID';
      await expenses.updateExpense(e.copyWith(amount: 20));
      await engine.syncNow();
      server.put('expense', e.id, {...server.rows['expense/${e.id}']!.data, 'amount': 55}); // other device
      await engine.syncNow();
      expect((await expenses.getExpenseById(e.id))!.amount, 20);
    });

    test('tombstone wins over a local edit: row removed, queued edit dropped', () async {
      final e = (await expenses.createExpense(exp()))!;
      await engine.syncNow();
      server.rejectIf = (op) => 'INVALID';
      await expenses.updateExpense(e.copyWith(amount: 20));
      await engine.syncNow();
      expect(engine.status.value.failed, 1);
      server.remove('expense', e.id);
      await engine.syncNow();
      expect(await expenses.getExpenseById(e.id), isNull);
      expect(await outbox(), isEmpty);
      expect(engine.status.value.failed, 0);
    });

    test('tombstone removes a synced row', () async {
      final e = (await expenses.createExpense(exp()))!;
      await engine.syncNow();
      server.remove('expense', e.id);
      await engine.syncNow();
      expect(await expenses.getExpenseById(e.id), isNull);
    });

    test('resetRequired: wipe synced rows (keep rows with queued ops), cursor 0, full pull', () async {
      final y = (await incomes.createIncome(inc()));
      server.rejectIf = (op) => op['data'] != null && (op['data'] as Map)['description'] == 'keep' ? 'NOPE' : null;
      final z = await incomes.createIncome(Income.fromJson({...inc().toJson(), 'description': 'keep'}));
      await engine.syncNow();
      expect(engine.status.value.failed, 1);
      server.remove('income', y.id);
      server.put('income', 'live', {'amount': 7, 'description': 'live', 'category': 'c', 'date': '2025-01-01'});
      server.purgeHorizon = server.rev + 10;
      server.pullLog.clear();
      await engine.syncNow();
      expect(server.pullLog, hasLength(2));
      expect(server.pullLog.last, 0);
      final ids = (await q('SELECT id FROM income')).map((r) => r['id']).toSet();
      expect(ids, {z.id, 'live'});
      expect(await state('cursor'), '${server.rev}');
      expect(engine.status.value.initialSyncDone, isTrue);
    });
  });

  group('migration v4 → v5', () {
    test('unsynced rows become outbox updates, soft-deleted rows become delete ops', () async {
      final dir = Directory.systemTemp.createTempSync('flowance_mig');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'm.db');
      const stamps = 'createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL, synced INTEGER NOT NULL DEFAULT 0, deleted INTEGER NOT NULL DEFAULT 0';
      var db = await databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(
              version: 4,
              onCreate: (d, _) async {
                await d.execute('CREATE TABLE expenses (id TEXT PRIMARY KEY, amount REAL NOT NULL, description TEXT NOT NULL, category TEXT NOT NULL, '
                    'date TEXT NOT NULL, tags TEXT, paymentMethod TEXT, note TEXT, accountId TEXT, $stamps)');
                await d.execute('CREATE TABLE budgets (id TEXT PRIMARY KEY, amount REAL NOT NULL, category TEXT NOT NULL, month INTEGER NOT NULL, year INTEGER NOT NULL, $stamps)');
                await d.execute('CREATE TABLE saving_goals (id TEXT PRIMARY KEY, name TEXT NOT NULL, targetAmount REAL NOT NULL, currentAmount REAL NOT NULL, '
                    'targetDate TEXT NOT NULL, description TEXT, iconName TEXT, $stamps)');
              }));
      Map<String, Object?> e(String id, int synced, int deleted) => {
            'id': id, 'amount': 5.0, 'description': 'x', 'category': 'food', 'date': '2025-01-01',
            'createdAt': '2025-01-01T00:00:00', 'updatedAt': '2025-01-01T00:00:00', 'synced': synced, 'deleted': deleted,
          };
      await db.insert('expenses', e('unsynced', 0, 0));
      await db.insert('expenses', e('synced', 1, 0));
      await db.insert('expenses', e('gone', 0, 1));
      await db.close();
      db = await databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(version: 5, onUpgrade: DBProvider.onUpgrade));
      final ops = (await db.query('outbox', orderBy: 'seq')).map(OutboxOp.fromRow).toList();
      expect(ops.map((o) => '${o.entityId}:${o.op}'), ['gone:delete', 'unsynced:update']);
      expect(ops.last.payload!['amount'], 5.0);
      expect((await db.query('expenses')).map((r) => r['id']).toSet(), {'unsynced', 'synced'});
      expect(await db.query('sync_state'), isEmpty);
      await db.close();
    });
  });
}
