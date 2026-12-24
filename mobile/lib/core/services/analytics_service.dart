import '../../models/budget_model.dart';
import '../../models/expense_model.dart';
import '../../models/income_model.dart';

class AnalyticsService {

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Inclusive range of the weekly (Mon-Sun) / monthly / yearly period containing [ref],
  /// shifted by [offset] periods. Same rules as the server's report.
  static (DateTime, DateTime) periodRange(String period, DateTime ref, [int offset = 0]) {
    final y = ref.year, m = ref.month, d = ref.day;
    switch (period) {
      case 'weekly':
        final mon = d - (ref.weekday - 1) + offset * 7;
        return (DateTime(y, m, mon), DateTime(y, m, mon + 6));
      case 'yearly':
        return (DateTime(y + offset, 1, 1), DateTime(y + offset, 12, 31));
      default:
        return (DateTime(y, m + offset, 1), DateTime(y, m + offset + 1, 0));
    }
  }

  /// One value per day (weekly/monthly) or per month (yearly) across the whole range,
  /// zero where nothing happened. [byKey] uses 'YYYY-MM-DD' (or 'YYYY-MM' for yearly) keys.
  static List<double> denseSeries(String period, DateTime start, DateTime end, Map<String, double> byKey) {
    if (period == 'yearly') {
      return [for (var m = 1; m <= 12; m++) byKey['${start.year}-${m.toString().padLeft(2, '0')}'] ?? 0];
    }
    final days = end.difference(start).inDays + 1;
    return [for (var i = 0; i < days; i++) byKey[_iso(DateTime(start.year, start.month, start.day + i))] ?? 0];
  }

  /// Percent change from [prev] to [cur]; null when there is nothing to compare with.
  static double? deltaPercent(double cur, double prev) => prev > 0 ? (cur - prev) / prev * 100 : null;

  /// Share of income kept, in percent (negative = overspent); null without income.
  static double? savingsRate(double income, double spent) => income > 0 ? (income - spent) / income * 100 : null;

  static String savingsHint(double? rate) {
    if (rate == null) return 'No income recorded for this period.';
    final r = rate.round();
    if (rate < 0) return 'You spent more than you earned. Look at the biggest categories below.';
    if (rate < 20) return 'You kept $r% of your income. Many people aim to keep about 20%.';
    return 'You kept $r% of your income. That is a healthy cushion.';
  }

  /// Categories whose spending is more than [ratio] times their previous-period amount.
  /// Needs a previous amount: a brand new category is not "unusual", just new. Biggest rise first.
  static List<String> unusualCategories(Map<String, double> cur, Map<String, double> prev, {double ratio = 1.5}) {
    final out = [for (final e in cur.entries) if ((prev[e.key] ?? 0) > 0 && e.value > prev[e.key]! * ratio) e.key];
    out.sort((a, b) => (cur[b]! - prev[b]!).compareTo(cur[a]! - prev[a]!));
    return out;
  }

  /// Income and expenses per sub-period: weekly = 7 days, monthly = weeks (7-day blocks), yearly = 12 months.
  /// [income]/[expenses] use the same keys as [denseSeries].
  static List<({String label, double income, double expenses})> barBuckets(
      String period, DateTime start, DateTime end, Map<String, double> income, Map<String, double> expenses) {
    final inc = denseSeries(period, start, end, income), exp = denseSeries(period, start, end, expenses);
    const days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'], months = ['J', 'F', 'M', 'A', 'M', 'J', 'J', 'A', 'S', 'O', 'N', 'D'];
    double sum(List<double> l, int a, int b) => l.sublist(a, b).fold(0.0, (t, v) => t + v);
    switch (period) {
      case 'weekly':
        return [for (var i = 0; i < inc.length; i++) (label: days[DateTime(start.year, start.month, start.day + i).weekday - 1], income: inc[i], expenses: exp[i])];
      case 'yearly':
        return [for (var i = 0; i < 12; i++) (label: months[i], income: inc[i], expenses: exp[i])];
      default:
        final n = (inc.length / 7).ceil();
        return [for (var w = 0; w < n; w++) (label: 'W${w + 1}', income: sum(inc, w * 7, (w * 7 + 7).clamp(0, inc.length)), expenses: sum(exp, w * 7, (w * 7 + 7).clamp(0, exp.length)))];
    }
  }

  /// A report in the same shape as the server's /analytics/reports, built from local rows.
  /// [expenses]/[incomes] should cover the previous period too. Transfers are never passed in:
  /// they are neither income nor spending.
  static Map<String, dynamic> localReport(List<Expense> expenses, String period, DateTime ref, {List<Income> incomes = const []}) {
    final (start, end) = periodRange(period, ref);
    final (pStart, pEnd) = periodRange(period, ref, -1);
    bool within(DateTime date, DateTime a, DateTime b) {
      final d = DateTime(date.year, date.month, date.day);
      return !d.isBefore(a) && !d.isAfter(b);
    }

    final cur = expenses.where((e) => within(e.date, start, end)).toList();
    final prev = expenses.where((e) => within(e.date, pStart, pEnd)).toList();
    final curInc = incomes.where((i) => within(i.date, start, end)).toList();
    final prevInc = incomes.where((i) => within(i.date, pStart, pEnd)).toList();
    double sum(Iterable<double> l) => l.fold<double>(0, (t, v) => t + v);
    final byCat = <String, double>{};
    final expByKey = <String, double>{}, incByKey = <String, double>{};
    String key(DateTime d) => _iso(d).substring(0, period == 'yearly' ? 7 : 10);
    for (final e in cur) {
      byCat[e.categoryKey] = (byCat[e.categoryKey] ?? 0) + e.amount;
      expByKey[key(e.date)] = (expByKey[key(e.date)] ?? 0) + e.amount;
    }
    for (final i in curInc) {
      incByKey[key(i.date)] = (incByKey[key(i.date)] ?? 0) + i.amount;
    }
    final total = sum(cur.map((e) => e.amount)), prevTotal = sum(prev.map((e) => e.amount));
    final inc = sum(curInc.map((i) => i.amount)), prevIncome = sum(prevInc.map((i) => i.amount));
    double? change(double c, double p) => p > 0 ? (c - p) / p * 100 : null;
    final keys = {...expByKey.keys, ...incByKey.keys}.toList()..sort();
    return {
      'period': period,
      'range': {'start': _iso(start), 'end': _iso(end)},
      'totalIncome': inc,
      'totalExpenses': total,
      'expensesByCategory': [for (final c in byCat.entries) {'category': c.key, 'total': c.value}],
      'series': [for (final k in keys) {'key': k, 'income': incByKey[k] ?? 0, 'expenses': expByKey[k] ?? 0}],
      'previous': {
        'totalIncome': prevIncome,
        'totalExpenses': prevTotal,
        'change': {'expenses': change(total, prevTotal), 'income': change(inc, prevIncome)},
      },
    };
  }

  /// Home data in the same shape as the server's /dashboard, from the rows of ONE month.
  /// [budgets] are that month's. Latest = newest 10 expenses and income together.
  static Map<String, dynamic> localDashboard(List<Expense> expenses, List<Income> incomes, List<Budget> budgets) {
    final byCat = <String, double>{};
    for (final e in expenses) {
      byCat[e.categoryKey] = (byCat[e.categoryKey] ?? 0) + e.amount;
    }
    final recent = <({DateTime date, DateTime created, Map<String, dynamic> row})>[
      for (final e in expenses)
        (date: e.date, created: e.createdAt, row: {'id': e.id, 'type': 'expense', 'amount': e.amount, 'category': e.categoryKey, 'description': e.description, 'accountId': e.accountId, 'date': _iso(e.date)}),
      for (final i in incomes)
        (date: i.date, created: i.createdAt, row: {'id': i.id, 'type': 'income', 'amount': i.amount, 'category': i.category, 'description': i.description, 'accountId': i.accountId, 'date': _iso(i.date)}),
    ]..sort((a, b) {
        final c = b.date.compareTo(a.date);
        return c != 0 ? c : b.created.compareTo(a.created);
      });
    return {
      'totalExpenses': expenses.fold<double>(0, (s, e) => s + e.amount),
      'totalIncome': incomes.fold<double>(0, (s, i) => s + i.amount),
      'spendingByCategory': [for (final c in byCat.entries) {'category': c.key, 'total': c.value}],
      'budgetUsage': [
        for (final b in budgets)
          {
            'category': b.categoryKey,
            'amount': b.amount,
            'spent': byCat[b.categoryKey] ?? 0,
            'percentUsed': b.amount > 0 ? (byCat[b.categoryKey] ?? 0) / b.amount * 100 : 0,
          }
      ],
      'recentTransactions': [for (final r in recent.take(10)) r.row],
    };
  }
  // Generate spending patterns based on expense data
  Map<String, dynamic> generateSpendingPatterns(List<Expense> expenses) {
    // Group expenses by category
    final categorySpending = <String, double>{};
    final categoryCount = <String, int>{};
    final dailySpending = <int, double>{};
    final weeklySpending = <int, double>{};

    // Track total spending
    double totalSpent = 0;

    // Track date ranges
    DateTime? oldestDate;
    DateTime? newestDate;

    for (final expense in expenses) {
      // Update category spending
      final categoryKey = expense.category.toString().split('.').last;
      categorySpending[categoryKey] =
          (categorySpending[categoryKey] ?? 0) + expense.amount;
      categoryCount[categoryKey] = (categoryCount[categoryKey] ?? 0) + 1;

      // Update daily spending
      final dayKey = expense.date.day;
      dailySpending[dayKey] = (dailySpending[dayKey] ?? 0) + expense.amount;

      // Update weekly spending (1-4 for weeks in a month)
      final weekKey = (expense.date.day / 7).ceil();
      weeklySpending[weekKey] = (weeklySpending[weekKey] ?? 0) + expense.amount;

      // Update total
      totalSpent += expense.amount;

      // Update date tracking
      if (oldestDate == null || expense.date.isBefore(oldestDate)) {
        oldestDate = expense.date;
      }
      if (newestDate == null || expense.date.isAfter(newestDate)) {
        newestDate = expense.date;
      }
    }

    // Calculate average transaction amounts
    final avgTransactionByCat = <String, double>{};
    categorySpending.forEach((category, total) {
      final count = categoryCount[category] ?? 1;
      avgTransactionByCat[category] = total / count;
    });

    // Calculate spending trends
    Map<String, dynamic> spendingTrend = {};
    if (expenses.isNotEmpty) {
      spendingTrend = {'daily': dailySpending, 'weekly': weeklySpending};
    }

    // Identify top spending categories
    final topCategories = categorySpending.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final topCategoriesList = topCategories
        .take(3)
        .map(
          (e) => {
            'category': e.key,
            'amount': e.value,
            'percentage': totalSpent > 0 ? (e.value / totalSpent) * 100 : 0,
          },
        )
        .toList();

    // Return consolidated analysis
    return {
      'totalSpent': totalSpent,
      'categorySpending': categorySpending,
      'topCategories': topCategoriesList,
      'averageTransactionByCategory': avgTransactionByCat,
      'spendingTrends': spendingTrend,
      'transactionCount': expenses.length,
      'dateRange': {
        'oldest': oldestDate?.toIso8601String(),
        'newest': newestDate?.toIso8601String(),
      },
    };
  }

  // Generate personalized saving recommendations based on spending patterns
  List<String> generateSavingRecommendations(
    Map<String, dynamic> spendingPatterns,
    Map<String, dynamic>? budgetComparison,
  ) {
    final recommendations = <String>[];

    // Default recommendations if no data is available
    if (spendingPatterns.isEmpty) {
      recommendations.add(
        'Start tracking your expenses regularly to get personalized saving recommendations.',
      );
      recommendations.add(
        'Set up a budget for each spending category to better manage your finances.',
      );
      return recommendations;
    }

    // Get spending data
    final totalSpent = spendingPatterns['totalSpent'] as double? ?? 0;
    final categorySpending =
        spendingPatterns['categorySpending'] as Map<String, dynamic>? ?? {};
    final topCategories = spendingPatterns['topCategories'] as List? ?? [];

    // Check if over budget
    bool isOverBudget = false;
    Map<String, dynamic> overBudgetCategories = {};

    if (budgetComparison != null) {
      final totalBudget = budgetComparison['totalBudget'] as double? ?? 0;
      isOverBudget = totalSpent > totalBudget;

      // Find categories that are over budget
      final categoryBudgets =
          budgetComparison['categoryComparison'] as Map<String, dynamic>? ?? {};
      categoryBudgets.forEach((category, data) {
        if (data is Map && data['spent'] > data['budget']) {
          overBudgetCategories[category] = data;
        }
      });
    }

    // Add general recommendation based on budget status
    if (isOverBudget) {
      recommendations.add(
        'You\'re currently over budget. Consider reviewing your spending in ${overBudgetCategories.keys.take(2).join(', ')} categories.',
      );
    }

    // Add recommendations based on top spending categories
    if (topCategories.isNotEmpty && topCategories.isNotEmpty) {
      final topCategory = topCategories[0]['category'];
      final topPercentage = topCategories[0]['percentage'] as double? ?? 0;

      if (topPercentage > 40) {
        recommendations.add(
          'Your $topCategory spending accounts for ${topPercentage.toStringAsFixed(1)}% of your total. Consider setting a stricter budget for this category.',
        );
      }
    }

    // Add category-specific recommendations
    if (categorySpending.containsKey('food') && categorySpending['food'] > 0) {
      recommendations.add(
        'Try meal planning and batch cooking to reduce your food expenses.',
      );
    }

    if (categorySpending.containsKey('entertainment') &&
        categorySpending['entertainment'] > 0) {
      recommendations.add(
        'Look for free or low-cost entertainment options to reduce discretionary spending.',
      );
    }

    if (categorySpending.containsKey('transportation') &&
        categorySpending['transportation'] > 0) {
      recommendations.add(
        'Consider carpooling, public transport, or biking to save on transportation costs.',
      );
    }

    // Add general saving recommendations
    recommendations.add(
      'Track your expenses regularly to identify areas where you can cut back.',
    );

    recommendations.add(
      'Set up automatic transfers to your savings account to make saving effortless.',
    );

    return recommendations;
  }
}
