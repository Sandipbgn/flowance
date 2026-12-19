import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../widgets/ui.dart';

class _Tx {
  final String id;
  final bool income;
  final double amount;
  final String title;
  final String category;
  final String? method;
  final DateTime date;
  final Map<String, dynamic>? raw; // income JSON, used to edit
  _Tx(this.id, this.income, this.amount, this.title, this.category, this.method, this.date, this.raw);
}

/// Every expense and income, newest first, grouped by day.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  List<_Tx> _all = [];
  bool _loading = true;
  String? _error;
  String _filter = 'all'; // all | expense | income

  @override
  void initState() {
    super.initState();
    _load();
  }

  double _num(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

  Future<void> _load() async {
    setState(() {
      _loading = _all.isEmpty;
      _error = null;
    });
    try {
      final expenses = await context.read<ExpenseRepository>().getExpenses();
      List<Map<String, dynamic>> incomes = [];
      try {
        incomes = await context.read<FinanceApi>().incomes();
      } catch (_) {
        _error = 'Income could not be loaded. Showing expenses only.';
      }
      final list = <_Tx>[
        for (final e in expenses)
          _Tx(e.id, false, e.amount, e.description, e.categoryKey, e.paymentMethod, e.date, null),
        for (final i in incomes)
          _Tx('${i['id']}', true, _num(i['amount']), '${i['description'] ?? ''}', '${i['category'] ?? 'other'}',
              i['receivingMethod'] as String?, DateTime.tryParse('${i['date']}') ?? DateTime.now(), i),
      ]..sort((a, b) => b.date.compareTo(a.date));
      if (!mounted) return;
      setState(() {
        _all = list;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load your activity. Pull down to try again.';
        _loading = false;
      });
    }
  }

  Future<void> _open(_Tx t) async {
    await Navigator.of(context).pushNamed(
      t.income ? AppRoutes.addIncome : AppRoutes.editExpense,
      arguments: t.income ? t.raw : t.id,
    );
    if (mounted) _load();
  }

  Future<bool> _confirmDelete(_Tx t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete this ${t.income ? 'income' : 'expense'}?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Delete', style: TextStyle(color: AppTheme.money(c, income: false)))),
        ],
      ),
    );
    if (ok != true) return false;
    try {
      if (t.income) {
        await context.read<FinanceApi>().deleteIncome(t.id);
      } else {
        await context.read<ExpenseRepository>().deleteExpense(t.id);
      }
      return true;
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not delete. Try again.')));
      return false;
    }
  }

  String _dayLabel(DateTime d, PreferencesService prefs) {
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final day = DateTime(d.year, d.month, d.day);
    if (day == today) return 'Today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return prefs.formatDate(d);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final shown = _all.where((t) => _filter == 'all' || (_filter == 'income') == t.income).toList();
    final groups = <DateTime, List<_Tx>>{};
    for (final t in shown) {
      groups.putIfAbsent(DateTime(t.date.year, t.date.month, t.date.day), () => []).add(t);
    }
    final days = groups.keys.toList()..sort((a, b) => b.compareTo(a));

    return Scaffold(
      appBar: AppBar(title: const Text('All activity')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'all', label: Text('All')),
                ButtonSegment(value: 'expense', label: Text('Expenses')),
                ButtonSegment(value: 'income', label: Text('Income')),
              ],
              selected: {_filter},
              onSelectionChanged: (s) => setState(() => _filter = s.first),
            ),
          ),
        ),
        if (_error != null)
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(_error!, style: Theme.of(context).textTheme.bodySmall)),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: shown.isEmpty
                      ? ListView(children: [
                          const SizedBox(height: 80),
                          Center(child: Text('Nothing here yet', style: Theme.of(context).textTheme.titleMedium)),
                          const SizedBox(height: 6),
                          Center(child: Text('Tap + on the home screen to add your first one.', style: Theme.of(context).textTheme.bodySmall)),
                        ])
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          children: [
                            for (final d in days) ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(2, 14, 2, 8),
                                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                  Text(_dayLabel(d, prefs), style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                                  Text(
                                    () {
                                      final net = groups[d]!.fold<double>(0, (s, t) => s + (t.income ? t.amount : -t.amount));
                                      return '${net >= 0 ? '+' : '−'}${prefs.formatMoney(net.abs())}';
                                    }(),
                                    style: Theme.of(context).textTheme.titleSmall,
                                  ),
                                ]),
                              ),
                              FlowCard(
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                child: Column(children: [
                                  for (var i = 0; i < groups[d]!.length; i++)
                                    _row(groups[d]![i], prefs, last: i == groups[d]!.length - 1),
                                ]),
                              ),
                            ],
                          ],
                        ),
                ),
        ),
      ]),
    );
  }

  Widget _row(_Tx t, PreferencesService prefs, {required bool last}) {
    final v = catVisual(t.category);
    return Dismissible(
      key: ValueKey('${t.income}-${t.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        color: AppTheme.errorColor,
        child: const Icon(Icons.delete_outline, color: Colors.white),
      ),
      confirmDismiss: (_) => _confirmDelete(t),
      onDismissed: (_) => setState(() => _all.removeWhere((x) => x.id == t.id && x.income == t.income)),
      child: InkWell(
        onTap: () => _open(t),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: AppTheme.rule(context)))),
          child: Row(children: [
            IconTile(icon: v.icon, color: v.color, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                Text('${capitalize(t.category)}${t.method == null ? '' : ' • ${capitalize(t.method!)}'}', style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
            const SizedBox(width: 8),
            Text(
              '${t.income ? '+' : '−'}${prefs.formatMoney(t.amount)}',
              style: AppTheme.amount(context, size: 14.5, color: t.income ? AppTheme.money(context, income: true) : null),
            ),
          ]),
        ),
      ),
    );
  }
}
