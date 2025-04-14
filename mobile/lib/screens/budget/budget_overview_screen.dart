import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/budget_service.dart';
import '../../core/services/expense_service.dart';
import '../../models/budget_model.dart';
import '../../models/expense_model.dart';

class BudgetOverviewScreen extends StatefulWidget {
  const BudgetOverviewScreen({super.key});

  @override
  _BudgetOverviewScreenState createState() => _BudgetOverviewScreenState();
}

class _BudgetOverviewScreenState extends State<BudgetOverviewScreen> {
  final currencyFormatter =
      NumberFormat.currency(locale: 'en_US', symbol: '\$');

  bool _isLoading = false;
  String? _errorMessage;
  List<Budget> _budgets = [];
  Map<ExpenseCategory, double> _expensesByCategory = {};
  int _selectedMonth = DateTime.now().month;
  int _selectedYear = DateTime.now().year;

  @override
  void initState() {
    super.initState();
    _loadBudgets();
  }

  Future<void> _loadBudgets() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authService = Provider.of<AuthService>(context, listen: false);
      final budgetService = Provider.of<BudgetService>(context, listen: false);
      final expenseService =
          Provider.of<ExpenseService>(context, listen: false);

      if (authService.token == null) {
        setState(() {
          _errorMessage = 'You must be logged in to view budget information';
          _isLoading = false;
        });
        return;
      }

      // Load budgets
      final budgets = await budgetService.getBudgets(
        token: authService.token!,
        month: _selectedMonth,
        year: _selectedYear,
      );

      // Load expenses for the selected month to calculate spending
      final firstDay = DateTime(_selectedYear, _selectedMonth, 1);
      final lastDay =
          DateTime(_selectedYear, _selectedMonth + 1, 0); // Last day of month

      final expenses = await expenseService.getExpenses(
        token: authService.token!,
        startDate: firstDay,
        endDate: lastDay,
      );

      // Calculate total spending by category
      final expensesByCategory = <ExpenseCategory, double>{};
      for (final expense in expenses) {
        expensesByCategory[expense.category] =
            (expensesByCategory[expense.category] ?? 0) + expense.amount;
      }

      setState(() {
        _budgets = budgets;
        _expensesByCategory = expensesByCategory;
      });
    } catch (e) {
      setState(() {
        _errorMessage = 'Failed to load budget information: $e';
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

    _loadBudgets();
  }

  String _getMonthName(int month) {
    return DateFormat('MMMM').format(DateTime(2022, month));
  }

  double _getSpentAmount(ExpenseCategory category) {
    return _expensesByCategory[category] ?? 0;
  }

  double _getBudgetAmount(ExpenseCategory category) {
    final budget = _budgets.firstWhere(
      (b) => b.category == category,
      orElse: () => Budget(
        id: '',
        amount: 0,
        category: category,
        month: _selectedMonth,
        year: _selectedYear,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
    return budget.amount;
  }

  double _getPercentage(ExpenseCategory category) {
    final budget = _getBudgetAmount(category);
    final spent = _getSpentAmount(category);

    if (budget <= 0) return 0;
    return (spent / budget) * 100;
  }

  Color _getProgressColor(double percentage) {
    if (percentage >= 100) {
      return Colors.red;
    } else if (percentage >= 75) {
      return Colors.orange;
    } else {
      return Colors.green;
    }
  }

  List<Widget> _buildCategoryCards() {
    final List<Widget> cards = [];

    // Add cards for categories with budgets first
    for (final budget in _budgets) {
      cards.add(_buildCategoryCard(budget.category));
    }

    // Add cards for categories with expenses but no budget
    for (final category in _expensesByCategory.keys) {
      if (!_budgets.any((b) => b.category == category)) {
        cards.add(_buildCategoryCard(category));
      }
    }

    // If no budgets or expenses, show all categories
    if (cards.isEmpty) {
      for (final category in ExpenseCategory.values) {
        cards.add(_buildCategoryCard(category));
      }
    }

    return cards;
  }

  Widget _buildCategoryCard(ExpenseCategory category) {
    final budgetAmount = _getBudgetAmount(category);
    final spentAmount = _getSpentAmount(category);
    final percentage = _getPercentage(category);
    final remaining = budgetAmount - spentAmount;

    final categoryName = category.toString().split('.').last.toUpperCase();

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
                Text(
                  categoryName,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit),
                  onPressed: () {
                    Navigator.pushNamed(
                      context,
                      AppRoutes.createBudget,
                      arguments: {
                        'category': category,
                        'month': _selectedMonth,
                        'year': _selectedYear,
                        'currentBudget': budgetAmount,
                      },
                    ).then((_) => _loadBudgets());
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: percentage >= 100 ? 1 : percentage / 100,
              backgroundColor: Colors.grey[200],
              color: _getProgressColor(percentage),
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Spent',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey,
                      ),
                    ),
                    Text(
                      currencyFormatter.format(spentAmount),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'Budget',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey,
                      ),
                    ),
                    Text(
                      currencyFormatter.format(budgetAmount),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Remaining',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey,
                      ),
                    ),
                    Text(
                      currencyFormatter.format(remaining),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: remaining < 0 ? Colors.red : Colors.green,
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'Progress',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey,
                      ),
                    ),
                    Text(
                      '${percentage.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: _getProgressColor(percentage),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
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
                  onPressed: () => _changeMonth(1),
                ),
              ],
            ),
          ),

          // Budget list
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _errorMessage != null
                    ? Center(
                        child: Text(_errorMessage!,
                            style: const TextStyle(color: Colors.red)))
                    : RefreshIndicator(
                        onRefresh: _loadBudgets,
                        child: ListView(
                          children: _buildCategoryCards(),
                        ),
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          Navigator.of(context)
              .pushNamed(AppRoutes.createBudget)
              .then((_) => _loadBudgets());
        },
        backgroundColor: AppTheme.accentColor,
        child: const Icon(Icons.add),
      ),
    );
  }
}
