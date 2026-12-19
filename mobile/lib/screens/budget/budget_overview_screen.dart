import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/preferences_service.dart';
import '../../core/repositories/budget_repository.dart';
import '../../core/repositories/expense_repository.dart';
import '../../models/budget_model.dart';
import '../../models/expense_model.dart';
import '../../widgets/ui.dart';

class BudgetOverviewScreen extends StatefulWidget {
  const BudgetOverviewScreen({super.key});

  @override
  _BudgetOverviewScreenState createState() => _BudgetOverviewScreenState();
}

class _BudgetOverviewScreenState extends State<BudgetOverviewScreen> {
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
      final budgetRepo = Provider.of<BudgetRepository>(context, listen: false);
      final expenseRepo =
          Provider.of<ExpenseRepository>(context, listen: false);

      // No auth required for viewing budgets locally; using local repository

      // Load budgets
      final budgets = await budgetRepo.getBudgets(
        month: _selectedMonth,
        year: _selectedYear,
      );

      // Load expenses for the selected month to calculate spending
      final firstDay = DateTime(_selectedYear, _selectedMonth, 1);
      final lastDay =
          DateTime(_selectedYear, _selectedMonth + 1, 0); // Last day of month

      final expenses = await expenseRepo.getExpenses(
        startDate: firstDay,
        endDate: lastDay,
      );
      if (!mounted) return;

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
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Failed to load budget information: $e';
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

  String _formatCategory(ExpenseCategory c) => capitalize(c.name);

  Future<void> _openBudget(ExpenseCategory category, double current) {
    return Navigator.pushNamed(
      context,
      AppRoutes.createBudget,
      arguments: {
        'category': category,
        'month': _selectedMonth,
        'year': _selectedYear,
        'currentBudget': current,
      },
    ).then((_) => _loadBudgets());
  }

  bool get _isCurrentMonth {
    final now = DateTime.now();
    return now.month == _selectedMonth && now.year == _selectedYear;
  }

  /// Where the bar would be today if spending were even across the month.
  double? get _pace {
    if (!_isCurrentMonth) return null;
    final days = DateTime(_selectedYear, _selectedMonth + 1, 0).day;
    return DateTime.now().day / days;
  }

  Color _statusColor(double pct) {
    if (pct > 100) return AppTheme.money(context, income: false);
    if (pct >= 80) return AppTheme.warningColor;
    return AppTheme.indigo;
  }

  Widget _summary(PreferencesService prefs, double budgeted, double spent) {
    final theme = Theme.of(context);
    final left = budgeted - spent;
    final over = left < 0;
    final frac = budgeted <= 0 ? 0.0 : spent / budgeted;
    final color = _statusColor(frac * 100);
    final pace = _pace;
    final used = (frac * 100).round();
    String note = 'Spent ${prefs.formatMoney(spent)} of ${prefs.formatMoney(budgeted)}.';
    if (pace != null) {
      final gone = (pace * 100).round();
      note = frac > pace + 0.05
          ? '$used% used, $gone% of the month gone: spending is ahead of pace. The dark tick is today.'
          : '$used% used, $gone% of the month gone: on track. The dark tick is today.';
    }
    return FlowCard(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(over ? 'Over budget by' : 'Left to spend', style: theme.textTheme.titleSmall),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(prefs.formatMoney(left.abs()), style: AppTheme.amount(context, size: 36, color: over ? color : null)),
        ),
        const SizedBox(height: 12),
        FlowBar(value: frac, color: color, height: 10, pace: pace),
        const SizedBox(height: 8),
        Text(note, style: theme.textTheme.bodySmall),
      ]),
    );
  }

  Widget _budgetRow(ExpenseCategory category, PreferencesService prefs) {
    final theme = Theme.of(context);
    final v = catVisual(category.name);
    final limit = _getBudgetAmount(category);
    final spent = _getSpentAmount(category);
    final pct = _getPercentage(category);
    final left = limit - spent;
    final over = left < 0;
    final near = !over && pct >= 80;
    final color = _statusColor(pct);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: FlowCard(
        onTap: () => _openBudget(category, limit),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(children: [
          Row(children: [
            IconTile(icon: v.icon, color: v.color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_formatCategory(category), style: theme.textTheme.titleMedium),
                Text(
                  over ? 'Over by ${prefs.formatMoney(left.abs())}' : near ? 'Close to the limit' : 'On track',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: over || near ? color : AppTheme.money(context, income: true)),
                ),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(prefs.formatMoney(left.abs()), style: AppTheme.amount(context, size: 16, color: over ? color : null)),
              Text(over ? 'over' : 'left', style: theme.textTheme.bodySmall),
            ]),
          ]),
          const SizedBox(height: 12),
          FlowBar(value: limit <= 0 ? 0 : spent / limit, color: color),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('${prefs.formatMoney(spent)} of ${prefs.formatMoney(limit)}', style: theme.textTheme.bodySmall),
          ),
        ]),
      ),
    );
  }

  Widget _unbudgetedRow(ExpenseCategory category, PreferencesService prefs) {
    final v = catVisual(category.name);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: FlowCard(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(children: [
          IconTile(icon: v.icon, color: v.color, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_formatCategory(category), style: Theme.of(context).textTheme.titleMedium),
              Text('Spent ${prefs.formatMoney(_getSpentAmount(category))}', style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
          TextButton(onPressed: () => _openBudget(category, 0), child: const Text('Set budget')),
        ]),
      ),
    );
  }

  Widget _empty() {
    final theme = Theme.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(32),
      children: [
        const SizedBox(height: 48),
        Icon(Icons.pie_chart_outline, size: 56, color: AppTheme.sub(context)),
        const SizedBox(height: 16),
        Text('No budgets for ${_getMonthName(_selectedMonth)}', textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text('Set a limit for a category and see how much is left as you spend.', textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
        const SizedBox(height: 20),
        Center(
          child: ElevatedButton(
            onPressed: () => Navigator.pushNamed(context, AppRoutes.createBudget).then((_) => _loadBudgets()),
            child: const Text('Set a budget'),
          ),
        ),
      ],
    );
  }

  Widget _content(PreferencesService prefs) {
    final budgeted = _budgets.map((b) => b.category).toSet().toList();
    budgeted.sort((a, b) => _getPercentage(b).compareTo(_getPercentage(a))); // most used first
    final unbudgeted = _expensesByCategory.keys
        .where((c) => !budgeted.contains(c) && (_expensesByCategory[c] ?? 0) > 0)
        .toList()
      ..sort((a, b) => _getSpentAmount(b).compareTo(_getSpentAmount(a)));
    if (budgeted.isEmpty) return _empty();

    final total = budgeted.fold<double>(0, (s, c) => s + _getBudgetAmount(c));
    final spent = budgeted.fold<double>(0, (s, c) => s + _getSpentAmount(c));
    final theme = Theme.of(context);

    return RefreshIndicator(
      onRefresh: _loadBudgets,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
        children: [
          _summary(prefs, total, spent),
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 20, 2, 10),
            child: Text('Limits by category', style: theme.textTheme.titleLarge),
          ),
          ...budgeted.map((c) => _budgetRow(c, prefs)),
          if (unbudgeted.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.fromLTRB(2, 14, 2, 10), child: Text('Spending without a budget', style: theme.textTheme.titleSmall)),
            ...unbudgeted.map((c) => _unbudgetedRow(c, prefs)),
          ],
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.pushNamed(context, AppRoutes.createBudget).then((_) => _loadBudgets()),
            icon: const Icon(Icons.add),
            label: const Text('Set a budget'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          IconButton(tooltip: 'Previous month', icon: const Icon(Icons.chevron_left), onPressed: () => _changeMonth(-1)),
          Text('${_getMonthName(_selectedMonth)} $_selectedYear', style: Theme.of(context).textTheme.titleMedium),
          IconButton(tooltip: 'Next month', icon: const Icon(Icons.chevron_right), onPressed: () => _changeMonth(1)),
        ]),
      ),
      Expanded(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _errorMessage != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text('Could not load budgets. Check your connection and try again.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: _loadBudgets, child: const Text('Try again')),
                      ]),
                    ),
                  )
                : _content(prefs),
      ),
    ]);
  }
}
