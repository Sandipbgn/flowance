import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/services/api_client.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../widgets/ui.dart';

/// Insight: spending patterns for a week, month or year (server reports + tips).
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key});

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  static const _periods = {'weekly': 'Week', 'monthly': 'Month', 'yearly': 'Year'};
  static const _vs = {'weekly': 'vs last week', 'monthly': 'vs last month', 'yearly': 'vs last year'};
  static const _title = {'weekly': 'Spent this week', 'monthly': 'Spent this month', 'yearly': 'Spent this year'};

  String _period = 'monthly';
  Map<String, dynamic>? _report;
  List<Map<String, dynamic>> _tips = [];
  List<Map<String, dynamic>> _budgets = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  double _num(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

  Future<void> _load() async {
    setState(() {
      _loading = _report == null;
      _error = null;
    });
    try {
      final api = context.read<FinanceApi>();
      final report = await api.report(_period);
      List<Map<String, dynamic>> tips = _tips, budgets = _budgets;
      try {
        tips = await api.insights();
        budgets = ((await api.dashboard())['budgetUsage'] as List? ?? []).cast<Map<String, dynamic>>().where((b) => b['category'] != null).toList();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _report = report;
        _tips = tips;
        _budgets = budgets;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : 'Could not load insights. Check your connection and try again.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prefs = context.watch<PreferencesService>();

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [for (final e in _periods.entries) ButtonSegment(value: e.key, label: Text(e.value))],
          selected: {_period},
          onSelectionChanged: (s) {
            setState(() => _period = s.first);
            _load();
          },
        ),
      ),
    );

    if (_loading) return Column(children: [header, const Expanded(child: Center(child: CircularProgressIndicator()))]);
    if (_report == null) {
      return Column(children: [
        header,
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(_error ?? 'No data yet.', textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: _load, child: const Text('Try again')),
              ]),
            ),
          ),
        ),
      ]);
    }

    final r = _report!;
    final spent = _num(r['totalExpenses']);
    final income = _num(r['totalIncome']);
    final change = (r['previous']?['change']?['expenses']);
    final series = ((r['series'] as List?) ?? []).cast<Map<String, dynamic>>();
    final values = series.map((s) => _num(s['expenses'])).toList();
    final cats = ((r['expensesByCategory'] as List?) ?? []).cast<Map<String, dynamic>>()
      ..sort((a, b) => _num(b['total']).compareTo(_num(a['total'])));
    final maxCat = cats.isEmpty ? 1.0 : _num(cats.first['total']);

    Widget changePill() {
      if (change == null) return const SizedBox.shrink();
      final c = _num(change);
      final up = c > 0;
      final color = up ? AppTheme.money(context, income: false) : AppTheme.money(context, income: true);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
        child: Text('${up ? '+' : '−'}${c.abs().toStringAsFixed(0)}% ${_vs[_period]}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
      );
    }

    return Column(children: [
      header,
      Expanded(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 110), children: [
            FlowCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                FittedBox(fit: BoxFit.scaleDown, child: Text(prefs.formatMoney(spent), style: theme.textTheme.displayMedium)),
                const SizedBox(height: 4),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Text(_title[_period]!, style: theme.textTheme.bodySmall),
                  changePill(),
                ]),
                const SizedBox(height: 14),
                values.length < 2
                    ? SizedBox(height: 70, child: Center(child: Text('Not enough data for a chart yet.', style: theme.textTheme.bodySmall)))
                    : TrendChart(values: values, height: 120),
              ]),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: _mini('Income', prefs.formatMoney(income), AppTheme.money(context, income: true))),
              const SizedBox(width: 10),
              Expanded(child: _mini('Spent', prefs.formatMoney(spent), null)),
              const SizedBox(width: 10),
              Expanded(child: _mini('Saved', prefs.formatMoney(income - spent), income - spent >= 0 ? AppTheme.indigo : AppTheme.money(context, income: false))),
            ]),
            const SizedBox(height: 12),
            FlowCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Category Breakdown', style: theme.textTheme.titleMedium),
                const SizedBox(height: 10),
                if (cats.isEmpty) Text('No spending in this period.', style: theme.textTheme.bodySmall),
                for (final c in cats)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(children: [
                      IconTile(icon: catVisual('${c['category']}').icon, color: catVisual('${c['category']}').color, size: 30),
                      const SizedBox(width: 10),
                      SizedBox(width: 104, child: Text(capitalize('${c['category']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
                      Expanded(child: FlowBar(value: _num(c['total']) / maxCat, color: catVisual('${c['category']}').color)),
                      const SizedBox(width: 10),
                      SizedBox(width: 70, child: Text(prefs.formatMoney(_num(c['total'])), textAlign: TextAlign.right, style: AppTheme.amount(context, size: 13))),
                    ]),
                  ),
              ]),
            ),
            if (_budgets.isNotEmpty) ...[
              const SizedBox(height: 12),
              FlowCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Budget Goals', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  for (final b in _budgets)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(children: [
                        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                          Text(capitalize('${b['category']}'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                          Text('${prefs.formatMoney(_num(b['spent']))} / ${prefs.formatMoney(_num(b['amount']))}', style: theme.textTheme.bodySmall),
                        ]),
                        const SizedBox(height: 7),
                        FlowBar(
                          value: _num(b['percentUsed']) / 100,
                          color: _num(b['percentUsed']) >= 100 ? AppTheme.money(context, income: false) : _num(b['percentUsed']) >= 80 ? AppTheme.warningColor : AppTheme.indigo,
                        ),
                      ]),
                    ),
                ]),
              ),
            ],
            if (_tips.isNotEmpty) ...[
              const SizedBox(height: 12),
              FlowCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Worth a look', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  for (final t in _tips.take(5))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(Icons.lightbulb_outline, size: 18, color: AppTheme.warningColor),
                        const SizedBox(width: 10),
                        Expanded(child: Text('${t['message'] ?? t['title'] ?? ''}', style: theme.textTheme.bodyMedium)),
                      ]),
                    ),
                ]),
              ),
            ],
          ]),
        ),
      ),
    ]);
  }

  Widget _mini(String label, String value, Color? color) => FlowCard(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: AppTheme.amount(context, size: 15, color: color))),
        ]),
      );
}
