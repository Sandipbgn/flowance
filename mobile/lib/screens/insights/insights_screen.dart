import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
// import 'package:fl_chart/fl_chart.dart'; // Temporarily commented out
import '../../core/constants/app_theme.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/expense_service.dart';
import '../../core/services/analytics_service.dart';
import '../../models/expense_model.dart';

class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key});

  @override
  _InsightsScreenState createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  final currencyFormatter =
      NumberFormat.currency(locale: 'en_US', symbol: '\$');
  final dateFormatter = DateFormat('MMM dd, yyyy');

  bool _isLoading = false;
  String? _errorMessage;

  List<Expense> _recentExpenses = [];
  Map<String, dynamic>? _monthlySummary;
  Map<String, dynamic>? _spendingPatterns;
  List<String>? _savingRecommendations;

  int _selectedMonth = DateTime.now().month;
  int _selectedYear = DateTime.now().year;

  @override
  void initState() {
    super.initState();
    _loadInsights();
  }

  Future<void> _loadInsights() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authService = Provider.of<AuthService>(context, listen: false);
      final expenseService =
          Provider.of<ExpenseService>(context, listen: false);
      final analyticsService =
          Provider.of<AnalyticsService>(context, listen: false);

      if (authService.token == null) {
        setState(() {
          _errorMessage = 'You must be logged in to view insights';
          _isLoading = false;
        });
        return;
      }

      // Get recent expenses
      final firstDayOfMonth = DateTime(_selectedYear, _selectedMonth, 1);
      final lastDayOfMonth = DateTime(_selectedYear, _selectedMonth + 1, 0);

      final expenses = await expenseService.getExpenses(
        token: authService.token!,
        startDate: firstDayOfMonth,
        endDate: lastDayOfMonth,
      );

      // Get monthly summary
      final monthlySummary = await analyticsService.getMonthlySpendingSummary(
        token: authService.token!,
        year: _selectedYear,
        month: _selectedMonth,
      );

      // Generate spending patterns and recommendations
      final spendingPatterns =
          analyticsService.generateSpendingPatterns(expenses);

      final savingRecommendations =
          analyticsService.generateSavingRecommendations(
        spendingPatterns,
        monthlySummary?['budgetComparison'] as Map<String, dynamic>?,
      );

      setState(() {
        _recentExpenses = expenses;
        _monthlySummary = monthlySummary;
        _spendingPatterns = spendingPatterns;
        _savingRecommendations = savingRecommendations;
      });
    } catch (e) {
      setState(() {
        _errorMessage = 'Failed to load insights: $e';
      });
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  void _changeMonth(int offset) {
    int newMonth = _selectedMonth + offset;
    int newYear = _selectedYear;

    if (newMonth > 12) {
      newMonth = 1;
      newYear += 1;
    } else if (newMonth < 1) {
      newMonth = 12;
      newYear -= 1;
    }

    setState(() {
      _selectedMonth = newMonth;
      _selectedYear = newYear;
    });

    _loadInsights();
  }

  String _getMonthName(int month) {
    return DateFormat('MMMM').format(DateTime(2022, month));
  }

  Color _getCategoryColor(String category) {
    try {
      final expenseCategory = ExpenseCategory.values.firstWhere(
        (e) => e.toString().split('.').last == category.toLowerCase(),
        orElse: () => ExpenseCategory.other,
      );

      switch (expenseCategory) {
        case ExpenseCategory.housing:
          return Colors.blue;
        case ExpenseCategory.transportation:
          return Colors.green;
        case ExpenseCategory.food:
          return Colors.orange;
        case ExpenseCategory.utilities:
          return Colors.purple;
        case ExpenseCategory.insurance:
          return Colors.teal;
        case ExpenseCategory.healthcare:
          return Colors.red;
        case ExpenseCategory.personal:
          return Colors.amber;
        case ExpenseCategory.entertainment:
          return Colors.pink;
        case ExpenseCategory.education:
          return Colors.indigo;
        case ExpenseCategory.savings:
          return Colors.cyan;
        case ExpenseCategory.debt:
          return Colors.deepOrange;
        default:
          return Colors.grey;
      }
    } catch (e) {
      return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(
                  child: Text(_errorMessage!,
                      style: const TextStyle(color: Colors.red)),
                )
              : RefreshIndicator(
                  onRefresh: _loadInsights,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Month selector
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.chevron_left),
                                onPressed: () => _changeMonth(-1),
                              ),
                              Text(
                                '${_getMonthName(_selectedMonth)} $_selectedYear',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.chevron_right),
                                onPressed:
                                    DateTime(_selectedYear, _selectedMonth)
                                            .isAfter(DateTime.now())
                                        ? null
                                        : () => _changeMonth(1),
                              ),
                            ],
                          ),
                        ),

                        // Monthly summary
                        if (_monthlySummary != null) _buildMonthlySummaryCard(),

                        const SizedBox(height: 16),

                        // Category spending chart (temporary text version)
                        if (_spendingPatterns != null)
                          _buildCategorySpendingTextVersion(),

                        const SizedBox(height: 16),

                        // Recommendations section
                        if (_savingRecommendations != null &&
                            _savingRecommendations!.isNotEmpty)
                          _buildRecommendationsCard(),
                      ],
                    ),
                  ),
                ),
    );
  }

  Widget _buildMonthlySummaryCard() {
    final totalSpent = _monthlySummary!['totalSpent'] as double? ?? 0.0;
    final totalBudget = _monthlySummary!['totalBudget'] as double? ?? 0.0;
    final difference = totalBudget - totalSpent;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Monthly Summary',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Icon(
                  difference >= 0 ? Icons.thumb_up : Icons.thumb_down,
                  color: difference >= 0 ? Colors.green : Colors.red,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildSummaryItem(
                  label: 'Total Spent',
                  value: currencyFormatter.format(totalSpent),
                  icon: Icons.money_off,
                  color: Colors.red,
                ),
                _buildSummaryItem(
                  label: 'Total Budget',
                  value: currencyFormatter.format(totalBudget),
                  icon: Icons.account_balance_wallet,
                  color: Colors.blue,
                ),
                _buildSummaryItem(
                  label: difference >= 0 ? 'Remaining' : 'Over Budget',
                  value: currencyFormatter.format(difference.abs()),
                  icon: difference >= 0 ? Icons.savings : Icons.warning,
                  color: difference >= 0 ? Colors.green : Colors.red,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryItem({
    required String label,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Column(
      children: [
        Icon(icon, color: color),
        const SizedBox(height: 8),
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: TextStyle(color: Colors.grey[600], fontSize: 12),
        ),
      ],
    );
  }

  // Temporary replacement for the chart that doesn't use fl_chart
  Widget _buildCategorySpendingTextVersion() {
    final categorySpending =
        _spendingPatterns!['categorySpending'] as Map<String, dynamic>? ?? {};

    if (categorySpending.isEmpty) {
      return const SizedBox.shrink();
    }

    // Calculate total for percentage
    double total = 0;
    categorySpending.forEach((key, value) {
      total += (value as double);
    });

    // Create sorted list of categories by spending amount
    final List<MapEntry<String, double>> sortedCategories = categorySpending
        .entries
        .map((e) => MapEntry(e.key, e.value as double))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Category Spending',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 16),

            // Placeholder for the chart
            Container(
              height: 100,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.grey.shade200,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.pie_chart, size: 32, color: Colors.grey.shade600),
                  const SizedBox(height: 8),
                  Text(
                    'Charts temporarily disabled',
                    style: TextStyle(color: Colors.grey.shade600),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),
            const Text(
              'Spending by Category',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),

            // Display spending breakdown as a list instead
            ...sortedCategories.map((entry) {
              final percentage = total > 0 ? (entry.value / total) * 100 : 0.0;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: _getCategoryColor(entry.key),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(entry.key),
                    ),
                    Text(
                      currencyFormatter.format(entry.value),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 45,
                      child: Text(
                        '${percentage.toStringAsFixed(1)}%',
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildRecommendationsCard() {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.lightbulb, color: AppTheme.accentColor),
                SizedBox(width: 8),
                Text(
                  'Recommendations',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ...(_savingRecommendations ?? []).map((recommendation) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.check_circle,
                      color: Colors.green,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(recommendation),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
