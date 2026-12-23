import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowance/core/services/analytics_service.dart';
import 'package:flowance/models/budget_model.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/screens/budget/create_budget_screen.dart';
import 'package:flowance/screens/insights/insights_screen.dart';
import 'package:flowance/widgets/budget_widgets.dart';

Expense ex(String cat, double amt, DateTime d) => Expense(
    id: '${d.microsecondsSinceEpoch}$cat$amt', amount: amt, description: 'x', category: Expense.parseCategory(cat).$1,
    customCategory: Expense.parseCategory(cat).$2, date: d, createdAt: d, updatedAt: d);

void main() {
  test('budget states: ok / close at threshold / over', () {
    expect(const BudgetStat(100, 50).state, BudgetState.ok);
    expect(const BudgetStat(100, 80).state, BudgetState.close);
    expect(const BudgetStat(100, 60, threshold: 50).state, BudgetState.close);
    expect(const BudgetStat(100, 100).state, BudgetState.close);
    expect(const BudgetStat(100, 100.01).state, BudgetState.over);
    expect(const BudgetStat(0, 10).state, BudgetState.over);
    expect(const BudgetStat(100, 150).urgency, greaterThan(const BudgetStat(100, 99).urgency));
  });

  test('daily allowance counts today and only applies to the current month', () {
    final now = DateTime(2026, 12, 20); // 12 days left incl. today
    expect(dailyAllowance(120, 12, 2026, now), 10);
    expect(dailyAllowance(-5, 12, 2026, now), 0);
    expect(dailyAllowance(120, 11, 2026, now), isNull);
  });

  test('amount validation', () {
    expect(validateBudgetAmount(''), isNotNull);
    expect(validateBudgetAmount('0'), isNotNull);
    expect(validateBudgetAmount('-3'), isNotNull);
    expect(validateBudgetAmount('abc'), isNotNull);
    expect(validateBudgetAmount('1000000001'), isNotNull);
    expect(validateBudgetAmount('1200,50'), isNull);
    expect(validateBudgetAmount('500'), isNull);
  });

  test('custom category survives budget json round trip', () {
    final b = Budget.fromJson({'id': '1', 'amount': 10, 'category': 'pets', 'month': 12, 'year': 2026,
      'createdAt': '2026-12-01T00:00:00.000Z', 'updatedAt': '2026-12-01T00:00:00.000Z'});
    expect(b.categoryKey, 'pets');
    expect(b.toJson()['category'], 'pets');
  });

  test('top 5 plus Other roll-up', () {
    final shares = topCategories({for (var i = 1; i <= 8; i++) 'c$i': i.toDouble()});
    expect(shares.length, 6);
    expect(shares.first.key, 'c8');
    expect(shares.last.key, isNull);
    expect(shares.last.total, 1 + 2 + 3);
    expect(topCategories({'a': 1}).length, 1);
  });

  test('weekly range is Mon-Sun; local report totals and change', () {
    final (a, b) = AnalyticsService.periodRange('weekly', DateTime(2026, 12, 20)); // a Sunday
    expect(a, DateTime(2026, 12, 14));
    expect(b, DateTime(2026, 12, 20));
    final r = AnalyticsService.localReport([
      ex('food', 30, DateTime(2026, 12, 15)),
      ex('pets', 20, DateTime(2026, 12, 20)),
      ex('food', 25, DateTime(2026, 12, 8)), // previous week
    ], 'weekly', DateTime(2026, 12, 18));
    expect(r['totalExpenses'], 50);
    expect(r['previous']['totalExpenses'], 25);
    expect(r['previous']['change']['expenses'], 100);
    expect(AnalyticsService.denseSeries('weekly', a, b, {'2026-12-15': 30}).length, 7);
    expect(AnalyticsService.denseSeries('yearly', DateTime(2026), DateTime(2026, 12, 31), {}).length, 12);
  });

  testWidgets('category sheet filters 60 options by search', (t) async {
    String? picked;
    await t.pumpWidget(MaterialApp(
      home: Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () async => picked = await pickCategory(c, options: [for (var i = 0; i < 60; i++) 'cat$i']), child: const Text('go')))),
    ));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'cat42');
    await t.pumpAndSettle();
    expect(find.text('Cat42'), findsOneWidget);
    expect(find.text('Cat41'), findsNothing);
    await t.tap(find.text('Cat42'));
    await t.pumpAndSettle();
    expect(picked, 'cat42');
  });
}
