// Integration test: the real SyncEngine + local repositories against the REAL NestJS server.
// Skipped unless FLOWANCE_IT_URL is set (e.g. http://localhost:3911), so a normal `flutter test` stays offline.
//   FLOWANCE_IT_URL=http://localhost:3911 fvm flutter test test/integration/sync_real_server_test.dart
// Devices are separate sqlite FILES in a temp dir; the single DBProvider is pointed at one at a time (use()).
import 'dart:io';
import 'package:flowance/core/json_safe.dart';
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/local/local_account_repository.dart';
import 'package:flowance/core/local/local_budget_repository.dart';
import 'package:flowance/core/local/local_catalog_repository.dart';
import 'package:flowance/core/local/local_expense_repository.dart';
import 'package:flowance/core/local/local_income_repository.dart';
import 'package:flowance/core/local/local_saving_goal_repository.dart';
import 'package:flowance/core/local/local_transfer_repository.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/secure_http.dart';
import 'package:flowance/core/sync/transport.dart';
import 'package:flowance/core/sync/sync_engine.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/models/budget_model.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/models/income_model.dart';
import 'package:flowance/models/saving_goal_model.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final url = Platform.environment['FLOWANCE_IT_URL'];

/// Real transport, with hooks to simulate a crash after the server applied a push, and to count pulls.
class _Wire implements SyncTransport {
  final SyncTransport inner;
  bool dropNextPushResponse = false;
  int pulls = 0;
  _Wire(this.inner);
  @override
  Future<Json> pull(int since, int limit) {
    pulls++;
    return inner.pull(since, limit);
  }

  @override
  Future<Json> push(List<Json> ops) async {
    final r = await inner.push(ops);
    if (dropNextPushResponse) {
      dropNextPushResponse = false;
      throw const SocketException('connection lost after the server applied the push');
    }
    return r;
  }
}

class Device {
  final String name, path;
  late AuthService auth;
  late ApiClient api;
  late _Wire wire;
  late SyncEngine engine;
  Device(this.name, this.path);

  Future<void> signIn(Future<void> Function(AuthService) how) async {
    FlutterSecureStorage.setMockInitialValues({});
    auth = AuthService(http: SecureHttp(baseUrl: url!), onSignedOut: () async {});
    await auth.ready;
    await how(auth);
    expect(auth.token, isNotNull, reason: '$name could not sign in');
    api = ApiClient(auth);
    wire = _Wire(ApiSyncTransport(api));
    engine = SyncEngine(db: DBProvider(), transport: wire, isAuthenticated: () => auth.token != null, observeLifecycle: false);
  }

  Future<List<Map<String, dynamic>>> rest(String path) async => jList(await api.get(path,
      query: {'/categories', '/payment-methods'}.contains(path) ? null : {'limit': '100'})); // server lists default to 50, max 100
}

void main() {
  if (url == null) {
    test('real-server sync', () {}, skip: 'set FLOWANCE_IT_URL to run');
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory tmp;
  late Device a, b, c;
  Device? current;
  late String email;
  const pw = 'Tr0ub4dor&3-horse';

  Future<void> use(Device d) async {
    current?.engine.stop();
    await DBProvider().close();
    DBProvider.opener = () => databaseFactoryFfi.openDatabase(d.path,
        options: OpenDatabaseOptions(
            version: DBProvider.schemaVersion,
            onCreate: DBProvider.onCreate,
            onUpgrade: DBProvider.onUpgrade,
            singleInstance: false));
    current = d;
  }

  Future<void> sync(Device d) async {
    await use(d);
    await d.engine.syncNow();
    expect(d.engine.status.value.state, SyncState.idle, reason: '${d.name} sync did not finish cleanly');
  }

  Future<List<Map<String, Object?>>> q(String sql) async => (await DBProvider().database).rawQuery(sql);
  Future<int> n(String table) async => (await q('SELECT COUNT(*) c FROM $table')).first['c'] as int;
  Future<List<String>> failures(Device d) async =>
      [for (final o in await d.engine.failedOps()) '${o.entity}/${o.op}: ${o.errorCode} ${o.errorMessage}'];
  String day(DateTime d) => d.toIso8601String().split('T').first;

  setUpAll(() async {
    HttpOverrides.global = null; // flutter_test stubs every HttpClient with a 400; we want the real network
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('flowance_it_');
    a = Device('A', '${tmp.path}/a.db');
    b = Device('B', '${tmp.path}/b.db');
    c = Device('C', '${tmp.path}/c.db');
    email = 'it${DateTime.now().microsecondsSinceEpoch}@test.dev';
    await a.signIn((s) async => await s.register(firstName: 'It', lastName: 'User', email: email, password: pw, dataPrivacyConsent: true));
    await b.signIn((s) async => await s.login(email: email, password: pw));
  });

  tearDownAll(() async {
    current?.engine.stop();
    await DBProvider().close();
    await tmp.delete(recursive: true);
  });

  late Account cash, bank;
  late Expense lunch;

  test('1. every entity created offline on A reaches the server', () async {
    await use(a);
    final accounts = LocalAccountRepository();
    cash = await accounts.createAccount(name: 'Cash', type: AccountType.cash, openingBalance: 100.5);
    bank = await accounts.createAccount(name: 'Bank', type: AccountType.bank, openingBalance: 1000);
    await accounts.updateAccount(bank.id, archived: false);
    // Like the UI: the name used on transactions is the one the repository returns.
    final pets = (await LocalCategoryRepository().createCategory('Pets', 'expense')).name;
    final gig = (await LocalCategoryRepository().createCategory('Side Gig', 'income')).name;
    final venmo = (await LocalPaymentMethodRepository().createPaymentMethod('Venmo')).name;
    lunch = (await LocalExpenseRepository().createExpense(Expense(
        id: '',
        amount: 12.34,
        description: 'lunch',
        category: ExpenseCategory.other,
        customCategory: pets,
        date: DateTime(2026, 3, 1),
        tags: 'a,b',
        note: 'n',
        paymentMethod: venmo,
        accountId: cash.id,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now())))!;
    await LocalExpenseRepository().createExpense(Expense(
        id: '', amount: 5, description: 'bus', category: ExpenseCategory.transportation, date: DateTime(2026, 3, 2), accountId: bank.id,
        createdAt: DateTime.now(), updatedAt: DateTime.now()));
    await LocalIncomeRepository().createIncome(Income(
        id: '', amount: 2000, description: 'pay', category: gig, date: DateTime(2026, 3, 3), receivingMethod: 'cash', accountId: bank.id,
        tags: 't', note: 'x', createdAt: DateTime.now(), updatedAt: DateTime.now()));
    await LocalTransferRepository().createTransfer(fromAccountId: bank.id, toAccountId: cash.id, amount: 25.25, date: DateTime(2026, 3, 4), note: 'atm');
    await LocalBudgetRepository().createBudget(Budget(
        id: '', amount: 500, category: ExpenseCategory.food, month: 3, year: 2026, createdAt: DateTime.now(), updatedAt: DateTime.now()));
    final goal = (await LocalSavingGoalRepository().createSavingGoal(SavingGoal(
        id: '', name: 'Trip', targetAmount: 1000, currentAmount: 0.1, targetDate: DateTime(2027, 1, 15, 10, 30), description: 'd', iconName: 'flight',
        createdAt: DateTime.now(), updatedAt: DateTime.now())))!;
    // 0.1 + 0.2 is 0.30000000000000004 in binary floating point; the server accepts at most 2 decimals.
    await LocalSavingGoalRepository().contributeFunds(goal.id, 0.2);

    await sync(a);
    final failed = await a.engine.failedOps();
    expect(failed.map((o) => '${o.entity}:${o.errorCode}:${o.errorMessage}'), isEmpty);
    expect(await n('outbox'), 0);

    expect((await a.rest('/accounts')).map((e) => e['name']), unorderedEquals(['Cash', 'Bank']));
    final acc = {for (final e in await a.rest('/accounts')) e['name']: e};
    expect(acc['Cash']!['balance'], 100.5 - 12.34 + 25.25);
    expect(acc['Bank']!['balance'], 1000 - 5 + 2000 - 25.25);
    final ex = await a.rest('/expenses');
    expect(ex.length, 2);
    final srvLunch = ex.firstWhere((e) => e['id'] == lunch.id);
    expect([srvLunch['amount'], srvLunch['category'], srvLunch['date'], srvLunch['tags'], srvLunch['paymentMethod'], srvLunch['accountId']],
        [12.34, 'pets', '2026-03-01', 'a,b', 'venmo', cash.id]);
    expect((await a.rest('/income')).single['receivingMethod'], 'cash');
    expect((await a.rest('/transfers')).single['amount'], 25.25);
    expect((await a.rest('/budgets')).single['category'], 'food');
    expect((await a.rest('/goals')).single['currentAmount'], 0.3);
    expect((await a.rest('/categories')).map((e) => e['name']), containsAll(['pets', 'side gig']));
    expect((await a.rest('/payment-methods')).map((e) => e['name']), contains('venmo'));
  });

  test('2. a fresh device B pulls everything; balances and rows match', () async {
    await sync(b);
    for (final t in ['accounts', 'expenses', 'income', 'transfers', 'budgets', 'saving_goals', 'categories', 'payment_methods']) {
      await use(a);
      final na = await n(t);
      await use(b);
      expect(await n(t), na, reason: t);
    }
    expect(await failures(b), isEmpty);
    final balances = {for (final x in await LocalAccountRepository().getAccounts()) x.name: x.balance};
    final srv = {for (final e in await b.rest('/accounts')) e['name']: e['balance']};
    expect(balances, srv);
    final l = (await LocalExpenseRepository().getExpenseById(lunch.id))!;
    expect([l.amount, l.categoryKey, day(l.date), l.paymentMethod], [12.34, 'pets', '2026-03-01', 'venmo']);
    final g = (await LocalSavingGoalRepository().getSavingGoals()).single;
    expect(g.currentAmount, 0.3);
    expect(day(g.targetDate), '2027-01-15');
  });

  test('2b. edits replace the server row, null fields clear, archive flows', () async {
    await use(a);
    final e = (await LocalExpenseRepository().getExpenses()).firstWhere((x) => x.description == 'bus');
    await LocalExpenseRepository().updateExpense(e.copyWith(amount: 6.5, note: 'n1', tags: 't1'));
    await sync(a);
    var srv = (await a.rest('/expenses')).firstWhere((x) => x['id'] == e.id);
    expect([srv['amount'], srv['note'], srv['tags']], [6.5, 'n1', 't1']);
    final cur = (await LocalExpenseRepository().getExpenseById(e.id))!;
    await LocalExpenseRepository().updateExpense(Expense(
        id: cur.id, amount: cur.amount, description: cur.description, category: cur.category, date: cur.date, accountId: cur.accountId,
        createdAt: cur.createdAt, updatedAt: cur.updatedAt)); // note and tags now null
    await LocalAccountRepository().updateAccount(bank.id, name: 'Bank 2', archived: true);
    await sync(a);
    expect(await failures(a), isEmpty);
    srv = (await a.rest('/expenses')).firstWhere((x) => x['id'] == e.id);
    expect([srv['note'], srv['tags']], [null, null]);
    final acc = (await a.rest('/accounts')).firstWhere((x) => x['id'] == bank.id);
    expect([acc['name'], acc['archived']], ['Bank 2', true]);
    await sync(b);
    await use(b);
    expect((await LocalAccountRepository().getAccountById(bank.id))!.archived, isTrue);
  });

  test('3. edit on A + delete on B converge, delete wins', () async {
    await use(a);
    await LocalExpenseRepository().updateExpense(lunch.copyWith(amount: 99));
    await use(b);
    expect(await LocalExpenseRepository().deleteExpense(lunch.id), isTrue);
    await sync(b);
    await sync(a); // pushes the edit (rejected DELETED), then pulls the tombstone
    expect(await failures(a), isEmpty, reason: 'the dead edit must be dropped, not left as an error');
    expect(await LocalExpenseRepository().getExpenseById(lunch.id), isNull);
    expect(await n('outbox'), 0);
    expect((await a.rest('/expenses')).where((e) => e['id'] == lunch.id), isEmpty);
    // The balance of Cash on A matches the server after convergence.
    final bal = {for (final x in await LocalAccountRepository().getAccounts()) x.name: x.balance};
    expect(bal['Cash'], (await a.rest('/accounts')).firstWhere((e) => e['name'] == 'Cash')['balance']);
  });

  test('4. a push whose response was lost is replayed without duplicates', () async {
    await use(a);
    await LocalExpenseRepository().createExpense(Expense(
        id: '', amount: 7, description: 'crash', category: ExpenseCategory.food, date: DateTime(2026, 4, 1), createdAt: DateTime.now(), updatedAt: DateTime.now()));
    a.wire.dropNextPushResponse = true;
    await a.engine.syncNow();
    expect(a.engine.status.value.state, SyncState.offline);
    expect(await n('outbox'), 1, reason: 'op stays queued (frozen) after the lost response');
    await sync(a); // same opId again → server answers `duplicate`
    expect(await n('outbox'), 0);
    expect((await a.rest('/expenses')).where((e) => e['description'] == 'crash').length, 1);
    await sync(b);
    await use(b);
    expect((await q("SELECT * FROM expenses WHERE description = 'crash'")).length, 1);
  });

  test('5. more than 500 changes: batched push, paged pull', () async {
    await use(a);
    final repo = LocalExpenseRepository();
    for (var i = 0; i < 620; i++) {
      await repo.createExpense(Expense(
          id: '', amount: 1 + i / 100, description: 'bulk $i', category: ExpenseCategory.other, date: DateTime(2026, 5, 1 + i % 28),
          createdAt: DateTime.now(), updatedAt: DateTime.now()));
    }
    await sync(a);
    expect(await failures(a), isEmpty);
    expect(await n('outbox'), 0);
    // device C: brand new, pulls everything in pages of 500
    await c.signIn((s) async => await s.login(email: email, password: pw));
    await sync(c);
    expect(c.wire.pulls, greaterThanOrEqualTo(2), reason: 'a 500-change page must be followed by another pull');
    expect(await n('expenses'), 620 + 1 /* bus */ + 1 /* crash */);
    expect((await q("SELECT SUM(amount) s FROM expenses WHERE description LIKE 'bulk %'")).first['s'] as double, closeTo(620 + 619 * 620 / 2 / 100, 0.001));
    expect(await failures(c), isEmpty);
  });

  test('6. a rejected op lands in failedOps with its code and the queue continues', () async {
    await use(b);
    await LocalAccountRepository().createAccount(name: 'cash', type: AccountType.other); // clashes with "Cash" (case-insensitive)
    final ok = await LocalExpenseRepository().createExpense(Expense(
        id: '', amount: 3, description: 'after the bad op', category: ExpenseCategory.food, date: DateTime(2026, 6, 1), createdAt: DateTime.now(), updatedAt: DateTime.now()));
    await b.engine.syncNow();
    final failed = await b.engine.failedOps();
    expect(failed.map((o) => [o.entity, o.errorCode]), [
      ['account', 'NAME_TAKEN']
    ]);
    expect((await b.rest('/expenses')).where((e) => e['id'] == ok!.id).length, 1, reason: 'the op after the rejected one was applied');
    await b.engine.discard(failed.single.opId);
    expect(await failures(b), isEmpty);
    expect((await q("SELECT * FROM accounts WHERE name = 'cash'")), isEmpty);
  });

  test('7. categories and payment methods flow, delete included', () async {
    await use(b);
    final cat = (await LocalCategoryRepository().getCategories(type: 'expense')).firstWhere((x) => x.name == 'pets');
    final pm = (await LocalPaymentMethodRepository().getPaymentMethods()).firstWhere((x) => x.name == 'venmo');
    expect(await LocalCategoryRepository().deleteCategory(cat.id), isTrue);
    expect(await LocalPaymentMethodRepository().deletePaymentMethod(pm.id), isTrue);
    await LocalCategoryRepository().createCategory('Gym', 'expense');
    await sync(b);
    expect(await failures(b), isEmpty);
    await sync(a);
    await use(a);
    expect((await LocalCategoryRepository().getCategories()).map((x) => x.name), containsAll(['gym', 'side gig']));
    expect((await LocalCategoryRepository().getCategories()).map((x) => x.name), isNot(contains('pets')));
    expect(await LocalPaymentMethodRepository().getPaymentMethods(), isEmpty);
    expect((await a.rest('/categories')).map((e) => e['name']), isNot(contains('pets')));
  });

  test('8. a cursor ahead of the server gets resetRequired (rev 0, no changes) and resyncs fully', () async {
    await use(c);
    final before = await n('expenses');
    await (await DBProvider().database).insert('sync_state', {'key': 'cursor', 'value': '99999999'}, conflictAlgorithm: ConflictAlgorithm.replace);
    await sync(c);
    expect(await n('expenses') >= before, isTrue);
    expect((await q("SELECT value FROM sync_state WHERE key = 'cursor'")).first['value'], isNot('99999999'));
    expect(await failures(c), isEmpty);
  });
}
