import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/services/analytics_service.dart';
import '../../core/services/api_client.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../models/expense_model.dart';
import '../reports/reports_screen.dart';

class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key});

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  bool _isLoading = false;
  String? _errorMessage;

  bool _smartLoading = false;
  String? _smartError;
  List<Map<String, dynamic>> _smartInsights = [];

  Map<String, dynamic>? _monthlySummary;
  Map<String, dynamic>? _spendingPatterns;
  List<String>? _savingRecommendations;

  int _selectedMonth = DateTime.now().month;
  int _selectedYear = DateTime.now().year;

  @override
  void initState() {
    super.initState();
    _loadSmartInsights();
    _loadInsights();
  }

  Future<void> _refreshAll() async {
    await Future.wait([
      _loadSmartInsights(),
      _loadInsights(),
    ]);
  }

  Future<void> _loadSmartInsights() async {
    if (!mounted) return;
    setState(() {
      _smartLoading = true;
      _smartError = null;
    });

    try {
      final api = Provider.of<FinanceApi>(context, listen: false);
      final items = await api.insights();
      if (!mounted) return;
      setState(() {
        _smartInsights = items;
        _smartLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _smartError = e is ApiException
            ? e.message
            : 'Unable to load smart insights. Please check your connection.';
        _smartLoading = false;
      });
    }
  }

  Future<void> _loadInsights() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authService = Provider.of<AuthService>(context, listen: false);
      final expenseRepo =
          Provider.of<ExpenseRepository>(context, listen: false);
      final analyticsService =
          Provider.of<AnalyticsService>(context, listen: false);

      final firstDayOfMonth = DateTime(_selectedYear, _selectedMonth, 1);
      final lastDayOfMonth = DateTime(_selectedYear, _selectedMonth + 1, 0);

      final expenses = await expenseRepo.getExpenses(
        startDate: firstDayOfMonth,
        endDate: lastDayOfMonth,
      );
      if (!mounted) return;

      Map<String, dynamic>? monthlySummary;
      if (authService.token != null) {
        monthlySummary = await analyticsService.getMonthlySpendingSummary(
          token: authService.token!,
          year: _selectedYear,
          month: _selectedMonth,
        );
        if (!mounted) return;
      } else {
        final totalSpent = expenses.fold(0.0, (sum, e) => sum + e.amount);
        final expensesByCategory = <String, double>{};
        for (final e in expenses) {
          final key = e.category.toString().split('.').last;
          expensesByCategory[key] = (expensesByCategory[key] ?? 0) + e.amount;
        }
        monthlySummary = {
          'totalSpent': totalSpent,
          'categorySpending': expensesByCategory,
          'budgetComparison': null,
        };
      }

      final spendingPatterns =
          analyticsService.generateSpendingPatterns(expenses);

      final savingRecommendations =
          analyticsService.generateSavingRecommendations(
        spendingPatterns,
        monthlySummary?['budgetComparison'] as Map<String, dynamic>?,
      );

      setState(() {
        _monthlySummary = monthlySummary;
        _spendingPatterns = spendingPatterns;
        _savingRecommendations = savingRecommendations;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Failed to load insights: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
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
    } catch (_) {
      return Colors.grey;
    }
  }

  (IconData, Color) _severityStyle(String? severity) {
    switch (severity) {
      case 'critical':
        return (Icons.error_outline, Colors.red);
      case 'warning':
        return (Icons.warning_amber_rounded, Colors.orange);
      case 'info':
      default:
        return (Icons.info_outline, Colors.blue);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();

    return DefaultTabController(
      length: 2,
      child: Material(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Column(
          children: [
            Material(
              color: Theme.of(context).colorScheme.surface,
              elevation: 1,
              child: TabBar(
                labelColor: AppTheme.primaryColor,
                unselectedLabelColor:
                    Theme.of(context).textTheme.bodySmall?.color,
                indicatorColor: AppTheme.primaryColor,
                tabs: const [
                  Tab(text: 'Insights'),
                  Tab(text: 'Reports'),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildInsightsTab(prefs),
                  const ReportsScreen(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInsightsTab(PreferencesService prefs) {
    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 8, bottom: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSmartInsightsCard(),
            const SizedBox(height: 8),
            // Month selector
            Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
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
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: Column(
                    children: [
                      Text(
                        _errorMessage!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.red),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: _loadInsights,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              if (_monthlySummary != null) _buildMonthlySummaryCard(prefs),
              const SizedBox(height: 16),
              if (_spendingPatterns != null) _buildCategorySpendingCard(),
              const SizedBox(height: 16),
              if (_savingRecommendations != null &&
                  _savingRecommendations!.isNotEmpty)
                _buildRecommendationsCard(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSmartInsightsCard() {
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
                const Row(
                  children: [
                    Icon(Icons.auto_awesome, color: AppTheme.primaryColor),
                    SizedBox(width: 8),
                    Text(
                      'Smart insights',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                if (_smartLoading)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_smartLoading && _smartInsights.isEmpty && _smartError == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_smartError != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _smartError!,
                    style: const TextStyle(color: AppTheme.errorColor),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _loadSmartInsights,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Retry'),
                  ),
                ],
              )
            else if (_smartInsights.isEmpty)
              Text(
                'No smart insights right now.',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              ...List.generate(_smartInsights.length, (i) {
                final item = _smartInsights[i];
                final (icon, color) =
                    _severityStyle(item['severity']?.toString());
                final message = item['message']?.toString() ?? '';

                return Padding(
                  padding: EdgeInsets.only(
                      bottom: i == _smartInsights.length - 1 ? 0 : 10),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: color.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: color.withOpacity(0.25)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, color: color, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            message,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildMonthlySummaryCard(PreferencesService prefs) {
    final totalSpent =
        (_monthlySummary!['totalSpent'] as num?)?.toDouble() ?? 0.0;
    final totalBudget =
        (_monthlySummary!['totalBudget'] as num?)?.toDouble() ?? 0.0;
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
                  value: prefs.formatMoney(totalSpent),
                  icon: Icons.money_off,
                  color: Colors.red,
                ),
                _buildSummaryItem(
                  label: 'Total Budget',
                  value: prefs.formatMoney(totalBudget),
                  icon: Icons.account_balance_wallet,
                  color: Colors.blue,
                ),
                _buildSummaryItem(
                  label: difference >= 0 ? 'Remaining' : 'Over Budget',
                  value: prefs.formatMoney(difference.abs()),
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

  Widget _buildCategorySpendingCard() {
    final categorySpending =
        _spendingPatterns!['categorySpending'] as Map<String, dynamic>? ?? {};

    if (categorySpending.isEmpty) {
      return const SizedBox.shrink();
    }

    double total = 0;
    categorySpending.forEach((key, value) {
      total += (value as num).toDouble();
    });

    final List<MapEntry<String, double>> sortedCategories = categorySpending
        .entries
        .map((e) => MapEntry(e.key, (e.value as num).toDouble()))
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
            SizedBox(
              height: 200,
              child: PieChart(
                PieChartData(
                  sections: sortedCategories.map((entry) {
                    final percentage =
                        total > 0 ? (entry.value / total) * 100 : 0.0;
                    return PieChartSectionData(
                      color: _getCategoryColor(entry.key),
                      value: entry.value,
                      title: percentage >= 5
                          ? '${percentage.toStringAsFixed(1)}%'
                          : '',
                      radius: 80,
                      titleStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    );
                  }).toList(),
                  sectionsSpace: 2,
                  centerSpaceRadius: 40,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: sortedCategories.map((entry) {
                final percentage =
                    total > 0 ? (entry.value / total) * 100 : 0.0;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: _getCategoryColor(entry.key),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${entry.key}: ${percentage.toStringAsFixed(1)}%',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                );
              }).toList(),
            ),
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
