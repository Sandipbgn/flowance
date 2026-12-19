import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import '../constants/api_constants.dart';
import '../../models/expense_model.dart';

class AnalyticsService {
  static final _logger = Logger('AnalyticsService');
  // Get monthly spending summary
  Future<Map<String, dynamic>?> getMonthlySpendingSummary({
    required String token,
    required int year,
    required int month,
  }) async {
    try {
      final uri = Uri.parse(
        '${ApiConstants.baseUrl}${ApiConstants.analyticsEndpoint}/monthly-summary',
      ).replace(
        queryParameters: {
          'year': year.toString(),
          'month': month.toString(),
        },
      );

      final response = await http.get(
        uri,
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
      return null;
    } catch (e) {
      _logger.severe('Error fetching monthly spending summary', e);
      return null;
    }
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
