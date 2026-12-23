import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flowance/core/repositories/account_repository.dart';
import 'package:flowance/core/repositories/expense_repository.dart';
import 'package:flowance/core/repositories/income_repository.dart';
import 'package:flowance/core/repositories/transfer_repository.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/screens/activity/activity_screen.dart';
import 'package:flowance/widgets/activity_widgets.dart';
import 'support/fake_repos.dart';

Tx tx(String id, double amt, String cat, DateTime d, {bool income = false, String title = '', String? method}) =>
    Tx(id, income, amt, title, cat, method, d, null);

Expense exp(String id, double a, String desc, String cat, DateTime d) => Expense(
    id: id, amount: a, description: desc, category: Expense.parseCategory(cat).$1, customCategory: Expense.parseCategory(cat).$2, date: d, paymentMethod: 'cash', createdAt: d, updatedAt: d);

Widget host(List<Expense> items) {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  return MultiProvider(
    providers: [
      Provider<ExpenseRepository>.value(value: FakeExpenses(items)),
      Provider<IncomeRepository>.value(value: FakeIncomes()),
      Provider<TransferRepository>.value(value: FakeTransfers()),
      Provider<AccountRepository>.value(value: FakeAccounts()),
      ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
    ],
    child: const MaterialApp(home: ActivityScreen()),
  );
}

void main() {
  final d1 = DateTime(2026, 12, 1), d2 = DateTime(2026, 12, 10), d3 = DateTime(2026, 11, 20);
  final all = [
    tx('1', 100, 'food', d1, title: 'Lunch', method: 'cash'),
    tx('2', 5000, 'salary', d2, income: true, title: 'Pay'),
    tx('3', 900, 'Food', d3, title: 'Dinner out', method: 'card'),
    tx('4', 20, 'transport', d2, title: 'Bus'),
  ];

  group('applyFilter', () {
    test('type, category (case-insensitive) and method', () {
      expect(applyFilter(all, const ActivityFilter(type: 'income')).map((t) => t.id), ['2']);
      expect(applyFilter(all, const ActivityFilter(categories: {'food'})).map((t) => t.id).toSet(), {'1', '3'});
      expect(applyFilter(all, const ActivityFilter(methods: {'card'})).map((t) => t.id), ['3']);
    });
    test('search matches note, category and payment', () {
      expect(applyFilter(all, const ActivityFilter(query: 'dinner')).length, 1);
      expect(applyFilter(all, const ActivityFilter(query: 'TRANS')).length, 1);
      expect(applyFilter(all, const ActivityFilter(query: 'card')).length, 1);
      expect(applyFilter(all, const ActivityFilter(query: 'zzz')), isEmpty);
    });
    test('date range is inclusive by day and amount bounds apply', () {
      expect(applyFilter(all, ActivityFilter(from: d1, to: d2)).length, 3);
      expect(applyFilter(all, ActivityFilter(from: d2, to: d2)).length, 2);
      expect(applyFilter(all, const ActivityFilter(minAmount: 100, maxAmount: 900)).length, 2);
    });
    test('sort modes', () {
      expect(applyFilter(all, const ActivityFilter(sort: ActivitySort.largest)).first.id, '2');
      expect(applyFilter(all, const ActivityFilter(sort: ActivitySort.oldest)).first.id, '3');
      expect(applyFilter(all, const ActivityFilter()).last.id, '3');
    });
    test('summary and active count', () {
      final s = summarize(all);
      expect((s.count, s.income, s.expense, s.net), (4, 5000.0, 1020.0, 3980.0));
      expect(const ActivityFilter(type: 'income', categories: {'a'}, query: 'x').activeCount, 2);
      expect(const ActivityFilter(query: 'x').cleared().isActive, false);
    });
    test('presets', () {
      final now = DateTime(2026, 12, 20); // a Sunday
      expect(presetRange('week', now), (DateTime(2026, 12, 14), DateTime(2026, 12, 20)));
      expect(presetRange('month', now), (DateTime(2026, 12, 1), DateTime(2026, 12, 31)));
      expect(presetRange('last', now), (DateTime(2026, 11, 1), DateTime(2026, 11, 30)));
    });
    test('route args build a pre-filtered screen', () {
      final w = ActivityScreen.fromArgs({'category': 'Food', 'type': 'expense', 'from': '2026-12-01'});
      expect(w.initial.categories, {'food'});
      expect(w.initial.type, 'expense');
      expect(w.initial.from, DateTime(2026, 12, 1));
    });
  });

  testWidgets('empty state invites adding a transaction', (t) async {
    await t.pumpWidget(host([]));
    await t.pumpAndSettle();
    expect(find.text('No transactions yet'), findsOneWidget);
    expect(find.text('Add transaction'), findsOneWidget);
  });

  testWidgets('filtered state shows no-results and Clear filters restores rows', (t) async {
    final now = DateTime.now();
    await t.pumpWidget(host([exp('a', 40, 'Coffee', 'food', now), exp('b', 70, 'Taxi', 'transport', now)]));
    await t.pumpAndSettle();
    expect(find.text('Coffee'), findsOneWidget);
    expect(find.text('Taxi'), findsOneWidget);

    await t.enterText(find.byType(TextField).first, 'nothing matches');
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('No matches'), findsOneWidget);
    expect(find.text('Coffee'), findsNothing);

    await t.tap(find.text('Clear filters'));
    await t.pumpAndSettle();
    expect(find.text('Coffee'), findsOneWidget);
    expect(find.text('Taxi'), findsOneWidget);
  });

  testWidgets('5000 rows build lazily', (t) async {
    final now = DateTime.now();
    await t.pumpWidget(host([for (var i = 0; i < 5000; i++) exp('$i', 10.0 + i, 'Item $i', 'food', now.subtract(Duration(days: i % 60)))]));
    await t.pumpAndSettle();
    expect(find.byType(Dismissible).evaluate().length, lessThan(40));
  });
}
