import 'package:flowance/core/local/local_attachment_repository.dart';
import 'dart:async';
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/repositories/account_repository.dart';
import 'package:flowance/core/repositories/budget_repository.dart';
import 'package:flowance/core/repositories/catalog_repository.dart';
import 'package:flowance/core/repositories/expense_repository.dart';
import 'package:flowance/core/repositories/income_repository.dart';
import 'package:flowance/core/repositories/transfer_repository.dart';
import 'package:flowance/core/routes/app_router.dart';
import 'package:flowance/core/services/analytics_service.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/core/sync/outbox.dart';
import 'package:flowance/core/sync/sync_engine.dart';
import 'package:flowance/models/budget_model.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/models/income_model.dart';
import 'package:flowance/screens/add/add_transaction_screen.dart';
import 'package:flowance/screens/dashboard/dashboard_screen.dart';
import 'package:flowance/widgets/sync_chip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_repos.dart';
import 'support/fake_sync_server.dart';

class _EmptyBudgets implements BudgetRepository {
  @override
  Future<List<Budget>> getBudgets({ExpenseCategory? category, int? month, int? year}) async => [];
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError();
}

/// Income repo whose create waits, to prove a second tap does not create a second row.
class _SlowIncomes extends FakeIncomes {
  final gate = Completer<void>();
  @override
  Future<Income> createIncome(Income i, {String source = 'manual', String? batchId}) async {
    await gate.future;
    return super.createIncome(i);
  }
}

SyncEngine _engine() => SyncEngine(db: DBProvider(), transport: FakeSyncServer(), isAuthenticated: () => true, observeLifecycle: false);

Expense _e(String id, double a, String cat, DateTime d) =>
    Expense(id: id, amount: a, description: id, category: Expense.parseCategory(cat).$1, customCategory: Expense.parseCategory(cat).$2, date: d, createdAt: d, updatedAt: d);

Income _i(String id, double a, DateTime d) => Income(id: id, amount: a, description: id, category: 'salary', date: d, createdAt: d, updatedAt: d);

Widget _app(Widget home, {SyncEngine? engine, FakeIncomes? incomes, FakeAccounts? accounts, FakeExpenses? expenses, RouteFactory? onGenerateRoute}) {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  return MultiProvider(
    providers: [
      if (engine != null) Provider<SyncEngine>.value(value: engine),
      Provider<ExpenseRepository>.value(value: expenses ?? FakeExpenses()),
      Provider<IncomeRepository>.value(value: incomes ?? FakeIncomes()),
      Provider<TransferRepository>.value(value: FakeTransfers()),
      Provider<AccountRepository>.value(value: accounts ?? FakeAccounts()),
      Provider<CategoryRepository>.value(value: FakeCategories()),
      Provider<PaymentMethodRepository>.value(value: FakePayments()),
      Provider<LocalAttachmentRepository>.value(value: FakeAttachmentRepo()),
      Provider<BudgetRepository>.value(value: _EmptyBudgets()),
      ChangeNotifierProvider(create: (_) => AuthService()),
      ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
    ],
    child: MaterialApp(home: Scaffold(body: home), onGenerateRoute: onGenerateRoute),
  );
}

void main() {
  group('sync chip label', () {
    test('states', () {
      expect(syncChipLabel(const SyncStatus()), 'Synced');
      expect(syncChipLabel(const SyncStatus(state: SyncState.syncing, pending: 2)), 'Syncing…');
      expect(syncChipLabel(const SyncStatus(state: SyncState.offline, pending: 3)), 'Offline · 3 waiting');
      expect(syncChipLabel(const SyncStatus(pending: 3)), '3 waiting');
      expect(syncChipLabel(const SyncStatus(state: SyncState.offline)), 'Offline');
      expect(syncChipLabel(const SyncStatus(failed: 2, pending: 1)), '2 need attention');
    });

    testWidgets('need attention is tappable and opens the sync screen; other states are not', (t) async {
      final engine = _engine();
      String? opened;
      await t.pumpWidget(_app(const Center(child: SyncChip()), engine: engine, onGenerateRoute: (s) {
        opened = s.name;
        return MaterialPageRoute(builder: (_) => const Scaffold(body: Text('sync screen')), settings: s);
      }));
      expect(find.text('Synced'), findsOneWidget);
      engine.status.value = const SyncStatus(state: SyncState.offline, pending: 3);
      await t.pump();
      expect(find.text('Offline · 3 waiting'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('sync_chip')));
      await t.pump();
      expect(opened, isNull);
      engine.status.value = const SyncStatus(failed: 2);
      await t.pump();
      await t.tap(find.text('2 need attention'));
      await t.pumpAndSettle();
      expect(opened, AppRoutes.syncStatus);
    });

    testWidgets('renders nothing without an engine', (t) async {
      await t.pumpWidget(_app(const SyncChip()));
      expect(find.byKey(const ValueKey('sync_chip')), findsNothing);
    });
  });

  group('local analytics', () {
    final now = DateTime(2026, 12, 15);
    test('report matches the server shape and never counts transfers (they are not passed in)', () {
      final r = AnalyticsService.localReport(
        [_e('a', 100, 'food', now), _e('b', 50, 'pets', DateTime(2026, 12, 2)), _e('old', 40, 'food', DateTime(2026, 11, 10))],
        'monthly',
        now,
        incomes: [_i('pay', 1000, DateTime(2026, 12, 1)), _i('oldpay', 500, DateTime(2026, 11, 1))],
      );
      expect(r['totalExpenses'], 150);
      expect(r['totalIncome'], 1000);
      expect(r['previous']['totalExpenses'], 40);
      expect(r['previous']['change']['income'], 100.0);
      expect((r['expensesByCategory'] as List).length, 2);
      expect((r['series'] as List).map((s) => s['key']), ['2026-12-01', '2026-12-02', '2026-12-15']);
    });

    test('dashboard shape: budgets, latest mixes income and expenses newest first', () {
      final b = Budget(id: 'b', amount: 200, category: ExpenseCategory.food, month: 12, year: 2026, createdAt: now, updatedAt: now);
      final d = AnalyticsService.localDashboard([_e('a', 100, 'food', now)], [_i('pay', 1000, DateTime(2026, 12, 20))], [b]);
      expect(d['totalExpenses'], 100);
      expect(d['totalIncome'], 1000);
      expect((d['budgetUsage'] as List).single['percentUsed'], 50);
      expect((d['recentTransactions'] as List).map((r) => r['id']), ['pay', 'a']);
    });

    test('5000 rows are summarised quickly', () {
      final rows = [for (var i = 0; i < 5000; i++) _e('$i', 1.0 + i % 7, 'food', DateTime(2026, 12, 1 + i % 28))];
      final sw = Stopwatch()..start();
      final r = AnalyticsService.localReport(rows, 'monthly', now);
      expect(r['totalExpenses'], greaterThan(0));
      expect(sw.elapsedMilliseconds, lessThan(500));
    });
  });

  group('add screen offline', () {
    setUp(() => Outbox.changes.value = 0);

    testWidgets('income saves through the repository with no network provider at all', (t) async {
      final incomes = FakeIncomes();
      await t.pumpWidget(_app(const AddTransactionScreen(income: true), incomes: incomes));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('amount_field')), '5');
      await t.pump();
      await t.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await t.pumpAndSettle();
      expect(incomes.created.single.amount, 5);
      expect(incomes.created.single.id, isEmpty); // the repository assigns the client-side uuid
    });

    testWidgets('a rapid double tap on Save creates one row', (t) async {
      final incomes = _SlowIncomes();
      await t.pumpWidget(_app(const AddTransactionScreen(income: true), incomes: incomes));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('amount_field')), '5');
      await t.pump();
      final save = find.byType(ElevatedButton);
      await t.tap(save);
      await t.pump();
      await t.tap(save, warnIfMissed: false); // disabled while saving
      incomes.gate.complete();
      await t.pumpAndSettle();
      expect(incomes.created.length, 1);
    });

    testWidgets('creating an account inline works without a connection and selects nothing else', (t) async {
      final accounts = FakeAccounts();
      t.view.physicalSize = const Size(1200, 4000);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(_app(const AddTransactionScreen(), accounts: accounts));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('account_chip')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('acc_add')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('acc_name')), 'Cash');
      await t.tap(find.widgetWithText(FilledButton, 'Add account'));
      await t.pumpAndSettle();
      expect(accounts.items.map((a) => a.name), ['Cash']);
      expect(find.text('Cash'), findsWidgets); // chip now shows the new account
    });
  });

  group('home', () {
    testWidgets('first sync on an empty device shows "Setting up your data", not the welcome card', (t) async {
      final engine = _engine();
      engine.status.value = const SyncStatus(state: SyncState.syncing);
      await t.pumpWidget(_app(const DashboardScreen(), engine: engine));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100)); // the spinner never settles
      expect(find.text('Setting up your data'), findsOneWidget);
      expect(find.text('Welcome to Flowance'), findsNothing);
      engine.status.value = const SyncStatus(initialSyncDone: true, lastSyncedAt: null);
      await t.pumpAndSettle();
      expect(find.text('Welcome to Flowance'), findsOneWidget);
    });

    testWidgets('shows local spending and refreshes after a local write', (t) async {
      final expenses = FakeExpenses([_e('lunch', 120, 'food', DateTime.now())]);
      await t.pumpWidget(_app(const DashboardScreen(), engine: _engine(), expenses: expenses));
      await t.pumpAndSettle();
      expect(find.text('Lunch'), findsNothing); // description is the id here; check totals instead
      expect(find.textContaining('120'), findsWidgets);
      expenses.items.add(_e('taxi', 80, 'transportation', DateTime.now()));
      Outbox.notifyChanged();
      await t.pumpAndSettle();
      expect(find.textContaining('200'), findsWidgets);
    });
  });
}
