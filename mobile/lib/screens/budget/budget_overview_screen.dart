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
import '../../widgets/budget_widgets.dart';
import '../../widgets/reload_on_sync.dart';
import '../../widgets/ui.dart';

class BudgetOverviewScreen extends StatefulWidget {
  const BudgetOverviewScreen({super.key});

  @override
  State<BudgetOverviewScreen> createState() => _BudgetOverviewScreenState();
}

class _BudgetOverviewScreenState extends State<BudgetOverviewScreen> with ReloadOnSync {
  @override
  Future<void> reloadFromSync() => _load();

  bool _loading = true;
  String? _error;
  List<Budget> _budgets = [];
  List<Expense> _expenses = [];
  Map<String, double> _spentByCat = {};
  Map<String, int> _thresholds = {};
  bool _showAllUnbudgeted = false;
  int _month = DateTime.now().month;
  int _year = DateTime.now().year;
  int _req = 0; // ignores slow answers from a month the user already left

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final req = ++_req;
    final month = _month, year = _year;
    setState(() {
      _loading = _budgets.isEmpty && _expenses.isEmpty;
      _error = null;
    });
    try {
      final budgetRepo = context.read<BudgetRepository>();
      final expenseRepo = context.read<ExpenseRepository>();
      final budgets = await budgetRepo.getBudgets(month: month, year: year);
      final expenses = await expenseRepo.getExpenses(
            startDate: DateTime(year, month, 1),
            endDate: DateTime(year, month + 1, 0),
          );
      final thresholds = await BudgetAlerts.getAll(budgets.map((b) => b.id));
      if (!mounted || req != _req) return;
      final byCat = <String, double>{};
      for (final e in expenses) {
        byCat[e.categoryKey] = (byCat[e.categoryKey] ?? 0) + e.amount;
      }
      setState(() {
        _budgets = budgets;
        _expenses = expenses;
        _spentByCat = byCat;
        _thresholds = thresholds;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || req != _req) return;
      setState(() {
        _error = 'Could not load your budgets. Pull down or tap Try again.';
        _loading = false;
      });
    }
  }

  void _changeMonth(int offset) {
    final d = DateTime(_year, _month + offset);
    setState(() {
      _month = d.month;
      _year = d.year;
      _budgets = [];
      _expenses = [];
      _spentByCat = {};
      _showAllUnbudgeted = false;
    });
    _load();
  }

  BudgetStat _stat(Budget b) => BudgetStat(b.amount, _spentByCat[b.categoryKey] ?? 0, threshold: _thresholds[b.id] ?? BudgetStat.defaultThreshold);

  bool get _isCurrentMonth {
    final now = DateTime.now();
    return now.month == _month && now.year == _year;
  }

  /// Where the bar would be today if spending were even across the month.
  double? get _pace => _isCurrentMonth ? DateTime.now().day / DateTime(_year, _month + 1, 0).day : null;

  Future<void> _open({Budget? edit, String? category}) async {
    final saved = await Navigator.pushNamed(context, AppRoutes.createBudget, arguments: {
      if (edit != null) 'budgetId': edit.id,
      if (category != null) 'category': category,
      'month': _month,
      'year': _year,
    });
    if (saved == true) _load();
  }

  Future<void> _delete(Budget b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${capitalize(b.categoryKey)} budget?'),
        content: const Text('Your spending stays as it is. Only the limit is removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final repo = context.read<BudgetRepository>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await repo.deleteBudget(b.id);
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not delete the budget. Try again.')));
      return;
    }
    _load();
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text('${capitalize(b.categoryKey)} budget deleted'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            await repo.createBudget(b);
            if (mounted) _load();
          },
        ),
      ));
  }

  Future<void> _details(Budget b) async {
    final stat = _stat(b);
    final from = DateTime(_year, _month, 1), to = DateTime(_year, _month + 1, 0);
    final recent = _expenses.where((e) => e.categoryKey == b.categoryKey).toList()..sort((a, c) => c.date.compareTo(a.date));
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _DetailsSheet(budget: b, stat: stat, recent: recent, month: _month, year: _year),
    );
    if (!mounted) return;
    if (action == 'edit') {
      await _open(edit: b);
    } else if (action == 'delete') {
      await _delete(b);
    } else if (action == 'all') {
      await Navigator.pushNamed(context, AppRoutes.activity, arguments: {'category': b.categoryKey, 'from': from, 'to': to});
    }
  }

  Widget _summary(PreferencesService prefs, double budgeted, double spent) {
    final theme = Theme.of(context);
    final stat = BudgetStat(budgeted, spent);
    final over = stat.left < 0;
    final color = budgetColor(context, stat.state == BudgetState.close ? BudgetState.ok : stat.state);
    final pace = _pace;
    final used = stat.percent.round();
    var note = 'Spent ${prefs.formatMoney(spent)} of ${prefs.formatMoney(budgeted)}.';
    if (pace != null) {
      final gone = (pace * 100).round();
      note = stat.fraction > pace + 0.05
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
          child: Text(prefs.formatMoney(stat.left.abs()), style: AppTheme.amount(context, size: 36, color: over ? color : null)),
        ),
        const SizedBox(height: 12),
        FlowBar(value: stat.fraction, color: color, height: 10, pace: pace),
        const SizedBox(height: 8),
        Text(note, style: theme.textTheme.bodySmall),
      ]),
    );
  }

  Widget _budgetRow(Budget b, PreferencesService prefs) {
    final theme = Theme.of(context);
    final v = catVisual(b.categoryKey);
    final stat = _stat(b);
    final color = budgetColor(context, stat.state);
    final over = stat.state == BudgetState.over;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: FlowCard(
        onTap: () => _details(b),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(children: [
          Row(children: [
            IconTile(icon: v.icon, color: v.color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(capitalize(b.categoryKey), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                const SizedBox(height: 3),
                Align(alignment: Alignment.centerLeft, child: StatusChip(stat.state)),
              ]),
            ),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(prefs.formatMoney(stat.left.abs()), style: AppTheme.amount(context, size: 16, color: over ? color : null)),
              Text(over ? 'over' : 'left', style: theme.textTheme.bodySmall),
            ]),
          ]),
          const SizedBox(height: 12),
          FlowBar(value: stat.fraction, color: color),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('${prefs.formatMoney(stat.spent)} of ${prefs.formatMoney(stat.limit)}', style: theme.textTheme.bodySmall),
          ),
        ]),
      ),
    );
  }

  Widget _unbudgetedRow(String category, PreferencesService prefs) {
    final v = catVisual(category);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: FlowCard(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(children: [
          IconTile(icon: v.icon, color: v.color, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(capitalize(category), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
              Text('Spent ${prefs.formatMoney(_spentByCat[category] ?? 0)}', style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
          TextButton(onPressed: () => _open(category: category), child: const Text('Set budget')),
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
        Text('No budgets for ${DateFormat('MMMM').format(DateTime(_year, _month))}', textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text('Set a limit for a category and see how much is left as you spend.', textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
        const SizedBox(height: 20),
        Center(child: ElevatedButton(onPressed: () => _open(), child: const Text('Create a budget'))),
      ],
    );
  }

  Widget _skeleton() => const Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Column(children: [
          SkeletonBlock(height: 150),
          SizedBox(height: 16),
          SkeletonBlock(height: 100),
          SizedBox(height: 10),
          SkeletonBlock(height: 100),
          SizedBox(height: 10),
          SkeletonBlock(height: 100),
        ]),
      );

  Widget _content(PreferencesService prefs) {
    final theme = Theme.of(context);
    final sorted = [..._budgets]..sort((a, b) => _stat(b).urgency.compareTo(_stat(a).urgency)); // urgent first
    final budgetedKeys = _budgets.map((b) => b.categoryKey).toSet();
    final unbudgeted = _spentByCat.keys.where((c) => !budgetedKeys.contains(c) && (_spentByCat[c] ?? 0) > 0).toList()
      ..sort((a, b) => _spentByCat[b]!.compareTo(_spentByCat[a]!));
    if (sorted.isEmpty) return RefreshIndicator(onRefresh: _load, child: _empty());

    final total = sorted.fold<double>(0, (s, b) => s + b.amount);
    final spent = sorted.fold<double>(0, (s, b) => s + (_spentByCat[b.categoryKey] ?? 0));
    final shown = _showAllUnbudgeted ? unbudgeted : unbudgeted.take(5).toList();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
        children: [
          _summary(prefs, total, spent),
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 20, 2, 10),
            child: Text('Limits by category', style: theme.textTheme.titleLarge),
          ),
          ...sorted.map((b) => _budgetRow(b, prefs)),
          if (unbudgeted.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.fromLTRB(2, 14, 2, 10), child: Text('Spending without a budget', style: theme.textTheme.titleSmall)),
            ...shown.map((c) => _unbudgetedRow(c, prefs)),
            if (unbudgeted.length > shown.length)
              Center(child: TextButton(onPressed: () => setState(() => _showAllUnbudgeted = true), child: Text('Show all ${unbudgeted.length}'))),
          ],
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _open(),
            icon: const Icon(Icons.add),
            label: const Text('Create a budget'),
          ),
          const SizedBox(height: 16),
          FlowCard(
            onTap: () => Navigator.pushNamed(context, AppRoutes.savings),
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            child: Row(children: [
              const IconTile(icon: Icons.savings_outlined, color: AppTheme.secondaryColor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Saving goals', style: theme.textTheme.titleMedium),
                  Text('Put money aside for something specific', style: theme.textTheme.bodySmall),
                ]),
              ),
              const Icon(Icons.chevron_right),
            ]),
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
          Text(DateFormat('MMMM yyyy').format(DateTime(_year, _month)), style: Theme.of(context).textTheme.titleMedium),
          IconButton(tooltip: 'Next month', icon: const Icon(Icons.chevron_right), onPressed: () => _changeMonth(1)),
        ]),
      ),
      Expanded(
        child: _loading
            ? _skeleton()
            : _error != null
                ? RefreshIndicator(onRefresh: _load, child: ErrorRetry(message: _error!, onRetry: _load))
                : _content(prefs),
      ),
    ]);
  }
}

class _DetailsSheet extends StatelessWidget {
  final Budget budget;
  final BudgetStat stat;
  final List<Expense> recent;
  final int month, year;
  const _DetailsSheet({required this.budget, required this.stat, required this.recent, required this.month, required this.year});

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final theme = Theme.of(context);
    final v = catVisual(budget.categoryKey);
    final color = budgetColor(context, stat.state);
    final over = stat.state == BudgetState.over;
    final perDay = dailyAllowance(stat.left, month, year, DateTime.now());
    final String hint;
    if (over) {
      hint = 'You are ${prefs.formatMoney(stat.left.abs())} over. Spending in this category now adds to the overage.';
    } else if (perDay != null) {
      hint = perDay == 0 ? 'Nothing left to spend this month.' : 'You can spend ${prefs.formatMoney(perDay)} a day for the rest of the month.';
    } else {
      hint = '${prefs.formatMoney(stat.left)} was left unspent.';
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconTile(icon: v.icon, color: v.color),
          const SizedBox(width: 12),
          Expanded(child: Text(capitalize(budget.categoryKey), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge)),
          StatusChip(stat.state),
        ]),
        const SizedBox(height: 18),
        Text(over ? 'Over budget by' : 'Left to spend', style: theme.textTheme.titleSmall),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(prefs.formatMoney(stat.left.abs()), style: AppTheme.amount(context, size: 34, color: over ? color : null)),
        ),
        const SizedBox(height: 10),
        FlowBar(value: stat.fraction, color: color, height: 10),
        const SizedBox(height: 6),
        Text('${prefs.formatMoney(stat.spent)} of ${prefs.formatMoney(stat.limit)} · ${stat.percent.round()}% used', style: theme.textTheme.bodySmall),
        const SizedBox(height: 12),
        Text(hint, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 20),
        Text('Recent in ${DateFormat('MMMM').format(DateTime(year, month))}', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        if (recent.isEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('No spending in this category yet.', style: theme.textTheme.bodySmall))
        else
          for (final e in recent.take(4))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(e.description.isEmpty ? capitalize(e.categoryKey) : e.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                    Text(DateFormat('d MMM').format(e.date), style: theme.textTheme.bodySmall),
                  ]),
                ),
                const SizedBox(width: 8),
                Text(prefs.formatMoney(e.amount), style: AppTheme.amount(context, size: 14)),
              ]),
            ),
        if (recent.isNotEmpty)
          TextButton(onPressed: () => Navigator.pop(context, 'all'), child: const Text('See all in Activity')),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: OutlinedButton.icon(onPressed: () => Navigator.pop(context, 'delete'), icon: const Icon(Icons.delete_outline), label: const Text('Delete'))),
          const SizedBox(width: 12),
          Expanded(child: ElevatedButton.icon(onPressed: () => Navigator.pop(context, 'edit'), icon: const Icon(Icons.edit_outlined), label: const Text('Edit'))),
        ]),
      ]),
    );
  }
}
