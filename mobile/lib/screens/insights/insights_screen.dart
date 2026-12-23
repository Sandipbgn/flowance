import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/analytics_service.dart';
import '../../core/services/api_client.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../models/expense_model.dart';
import '../../widgets/budget_widgets.dart';
import '../../widgets/ui.dart';
import 'insight_widgets.dart';

/// One category row in the breakdown. [key] is null for the "Other" roll-up.
class CategoryShare {
  final String? key;
  final double total;
  const CategoryShare(this.key, this.total);
}

/// Biggest [top] categories plus one "Other" row for the rest (only when there is a rest).
List<CategoryShare> topCategories(Map<String, double> totals, {int top = 5}) {
  final sorted = totals.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
  final out = [for (final e in sorted.take(top)) CategoryShare(e.key, e.value)];
  final rest = sorted.skip(top).fold<double>(0, (s, e) => s + e.value);
  if (rest > 0) out.add(CategoryShare(null, rest));
  return out;
}

/// Insight: spending patterns for a week, month or year, with a previous/next period navigator.
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key});

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  static const _periods = {'weekly': 'Week', 'monthly': 'Month', 'yearly': 'Year'};
  static const _vs = {'weekly': 'last week', 'monthly': 'last month', 'yearly': 'last year'};
  static const _now = {'weekly': 'This week', 'monthly': 'This month', 'yearly': 'This year'};

  String _period = 'monthly';
  int _offset = 0; // 0 = current period, -1 = the one before, ...
  Map<String, dynamic>? _report;
  List<Expense> _expenses = []; // local, current period only
  List<Map<String, dynamic>> _tips = [];
  Map<String, dynamic>? _prev; // previous period's report, for per-category change
  List<Map<String, dynamic>> _accounts = [];
  bool _compare = true;
  bool _offline = false;
  bool _loading = true;
  String? _error;
  int _req = 0; // ignores slow answers for a period the user already left

  @override
  void initState() {
    super.initState();
    _load();
  }

  double _num(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

  /// Any day inside the shown period.
  DateTime get _ref {
    final n = DateTime.now();
    return switch (_period) {
      'weekly' => DateTime(n.year, n.month, n.day + _offset * 7),
      'yearly' => DateTime(n.year + _offset, 6, 15),
      _ => DateTime(n.year, n.month + _offset, 15),
    };
  }

  DateTime get _prevRef {
    final n = DateTime.now();
    return switch (_period) {
      'weekly' => DateTime(n.year, n.month, n.day + (_offset - 1) * 7),
      'yearly' => DateTime(n.year + _offset - 1, 6, 15),
      _ => DateTime(n.year, n.month + _offset - 1, 15),
    };
  }

  (DateTime, DateTime) get _range => AnalyticsService.periodRange(_period, _ref);

  String get _label {
    final (a, b) = _range;
    return switch (_period) {
      'weekly' => a.month == b.month ? '${a.day}–${DateFormat('d MMM').format(b)}' : '${DateFormat('d MMM').format(a)} – ${DateFormat('d MMM').format(b)}',
      'yearly' => '${a.year}',
      _ => DateFormat('MMMM yyyy').format(a),
    };
  }

  void _setPeriod(String p) {
    setState(() {
      _period = p;
      _offset = 0;
      _report = null;
    });
    _load();
  }

  void _shift(int d) {
    if (_offset + d > 0) return; // nothing to show in the future
    setState(() {
      _offset += d;
      _report = null;
    });
    _load();
  }

  Future<void> _load() async {
    final req = ++_req;
    final ref = _ref, period = _period, offset = _offset;
    final (start, end) = AnalyticsService.periodRange(period, ref);
    final (prevStart, _) = AnalyticsService.periodRange(period, ref, -1);
    final prevRef = _prevRef;
    final client = context.read<ApiClient>();
    setState(() {
      _loading = _report == null;
      _error = null;
    });
    final api = context.read<FinanceApi>();
    final repo = context.read<ExpenseRepository>();

    List<Expense>? local;
    try {
      local = await repo.getExpenses(startDate: prevStart, endDate: end);
    } catch (_) {}
    Map<String, dynamic>? report;
    var offline = false;
    try {
      report = await api.report(period, date: ref);
    } catch (_) {
      offline = true;
      if (local != null) report = AnalyticsService.localReport(local, period, ref);
    }
    var tips = <Map<String, dynamic>>[];
    var accounts = <Map<String, dynamic>>[];
    Map<String, dynamic>? prev;
    if (!offline) {
      try {
        prev = await api.report(period, date: prevRef);
      } catch (_) {}
      if (offset == 0) {
        try {
          tips = await api.insights();
        } catch (_) {}
        try {
          // Balances per account; skipped quietly if the server has no /accounts.
          final a = await client.get('/accounts');
          accounts = [for (final x in (a as List).cast<Map<String, dynamic>>()) if (x['archived'] != true) x];
        } catch (_) {}
      }
    } else if (local != null) {
      prev = AnalyticsService.localReport(local, period, prevRef);
    }
    if (!mounted || req != _req) return;
    setState(() {
      _report = report;
      _offline = offline;
      _tips = tips;
      _accounts = accounts;
      _prev = prev;
      _expenses = [
        for (final e in local ?? const <Expense>[])
          if (!DateTime(e.date.year, e.date.month, e.date.day).isBefore(start) && !DateTime(e.date.year, e.date.month, e.date.day).isAfter(end)) e
      ];
      _error = report == null ? 'Could not load insights. Check your connection and try again.' : null;
      _loading = false;
    });
  }

  void _openActivity(String category) {
    final (a, b) = _range;
    Navigator.pushNamed(context, AppRoutes.activity, arguments: {'category': category, 'from': a, 'to': b});
  }

  @override
  Widget build(BuildContext context) {
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Column(children: [
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [for (final e in _periods.entries) ButtonSegment(value: e.key, label: Text(e.value))],
            selected: {_period},
            onSelectionChanged: (s) => _setPeriod(s.first),
          ),
        ),
        Row(children: [
          IconButton(tooltip: 'Previous ${_periods[_period]!.toLowerCase()}', icon: const Icon(Icons.chevron_left), onPressed: () => _shift(-1)),
          Expanded(
            child: Column(children: [
              Text(_label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
              if (_offset == 0) Text(_now[_period]!, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
          IconButton(tooltip: 'Next ${_periods[_period]!.toLowerCase()}', icon: const Icon(Icons.chevron_right), onPressed: _offset == 0 ? null : () => _shift(1)),
        ]),
      ]),
    );

    final Widget body;
    if (_loading) {
      body = const Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Column(children: [
          SkeletonBlock(height: 200),
          SizedBox(height: 12),
          Row(children: [Expanded(child: SkeletonBlock(height: 72)), SizedBox(width: 10), Expanded(child: SkeletonBlock(height: 72))]),
          SizedBox(height: 12),
          SkeletonBlock(height: 220),
        ]),
      );
    } else if (_report == null) {
      body = RefreshIndicator(onRefresh: _load, child: ErrorRetry(message: _error ?? 'No data yet.', onRetry: _load));
    } else {
      body = RefreshIndicator(onRefresh: _load, child: _content());
    }
    return Column(children: [header, Expanded(child: body)]);
  }

  Widget _delta(num? change, {required bool incomeUp}) {
    if (change == null) return const SizedBox.shrink();
    final c = change.toDouble();
    final up = c > 0;
    final good = up == incomeUp;
    final color = AppTheme.money(context, income: c == 0 ? true : good);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
      child: FittedBox(fit: BoxFit.scaleDown, child: Text('${up ? '↑' : c < 0 ? '↓' : ''} ${c.abs().toStringAsFixed(0)}% vs ${_vs[_period]}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color))),
    );
  }

  Widget _content() {
    final theme = Theme.of(context);
    final prefs = context.watch<PreferencesService>();
    final r = _report!;
    final spent = _num(r['totalExpenses']);
    final income = _num(r['totalIncome']);
    final change = (r['previous']?['change']) as Map?;
    final (start, end) = _range;

    final byKey = {for (final s in ((r['series'] as List?) ?? []).cast<Map>()) '${s['key']}': _num(s['expenses'])};
    final values = AnalyticsService.denseSeries(_period, start, end, byKey);
    final cats = <String, double>{};
    for (final c in ((r['expensesByCategory'] as List?) ?? []).cast<Map>()) {
      cats['${c['category']}'] = _num(c['total']);
    }
    final shares = topCategories(cats);

    final today = DateTime.now();
    final todayDay = DateTime(today.year, today.month, today.day);
    final elapsed = !todayDay.isBefore(start) && !todayDay.isAfter(end) ? todayDay.difference(start).inDays + 1 : end.difference(start).inDays + 1;
    final perDay = spent / elapsed;
    Expense? biggest;
    for (final e in _expenses) {
      if (biggest == null || e.amount > biggest.amount) biggest = e;
    }
    final hasIncome = !_offline;
    final saved = income - spent;
    final rate = hasIncome ? AnalyticsService.savingsRate(income, spent) : null;
    final prevCats = <String, double>{
      for (final c in ((_prev?['expensesByCategory'] as List?) ?? []).cast<Map>()) '${c['category']}': _num(c['total'])
    };
    final canCompare = _prev != null;
    final unusual = _compare && canCompare ? AnalyticsService.unusualCategories(cats, prevCats) : const <String>[];
    final incByKey = {for (final s in ((r['series'] as List?) ?? []).cast<Map>()) '${s['key']}': _num(s['income'])};
    final buckets = AnalyticsService.barBuckets(_period, start, end, incByKey, byKey);
    final activeDays = byKey.values.where((v) => v > 0).length;

    final empty = spent <= 0 && income <= 0;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
      children: [
        if (_offline)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FlowCard(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                const Icon(Icons.cloud_off_outlined, size: 18, color: AppTheme.warningColor),
                const SizedBox(width: 10),
                Expanded(child: Text('You are offline. Showing spending saved on this phone; income is not available.', style: theme.textTheme.bodySmall)),
              ]),
            ),
          ),
        if (!empty && canCompare)
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            dense: true,
            title: Text('Compare with ${_vs[_period]}'),
            value: _compare,
            onChanged: (v) => setState(() => _compare = v),
          ),
        if (!empty && activeDays < (_period == 'yearly' ? 2 : 3))
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FlowCard(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Icon(Icons.hourglass_empty, size: 18, color: AppTheme.sub(context)),
                const SizedBox(width: 10),
                Expanded(child: Text('Add a few more days of data and your trends will show up here.', style: theme.textTheme.bodySmall)),
              ]),
            ),
          ),
        if (empty)
          FlowCard(
            padding: const EdgeInsets.all(28),
            child: Column(children: [
              Icon(Icons.insights_outlined, size: 48, color: AppTheme.sub(context)),
              const SizedBox(height: 12),
              Text('Nothing to show for $_label', style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text('Add a transaction, or look at another period.', style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton(onPressed: () => Navigator.pushNamed(context, AppRoutes.addExpense), child: const Text('Add a transaction')),
            ]),
          )
        else ...[
          FlowCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Spent', style: theme.textTheme.bodySmall),
              FittedBox(fit: BoxFit.scaleDown, child: Text(prefs.formatMoney(spent), style: theme.textTheme.displayMedium)),
              const SizedBox(height: 6),
              if (_compare) Wrap(spacing: 8, runSpacing: 6, children: [_delta(change?['expenses'] as num?, incomeUp: false)]),
              const SizedBox(height: 14),
              values.where((v) => v > 0).length < 2
                  ? SizedBox(height: 70, child: Center(child: Text('Not enough data for a chart yet.', style: theme.textTheme.bodySmall)))
                  : TrendChart(values: values, height: 120),
            ]),
          ),
          const SizedBox(height: 12),
          if (hasIncome && buckets.any((b) => b.income > 0 || b.expenses > 0)) ...[
            FlowCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('Income vs spending', style: theme.textTheme.titleMedium)),
                  _legend(AppTheme.money(context, income: true), 'Income'),
                  const SizedBox(width: 12),
                  _legend(AppTheme.money(context, income: false), 'Spent'),
                ]),
                const SizedBox(height: 12),
                IncomeExpenseBars(buckets: buckets),
              ]),
            ),
            const SizedBox(height: 12),
          ],
          if (hasIncome)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: _tile('Income', prefs.formatMoney(income), AppTheme.money(context, income: true), delta: _compare ? _delta(change?['income'] as num?, incomeUp: true) : null)),
              const SizedBox(width: 10),
              Expanded(child: _tile('Savings rate', rate == null ? '—' : '${rate.round()}%', rate == null || rate >= 0 ? AppTheme.indigo : AppTheme.money(context, income: false), note: rate == null ? 'No income recorded' : '${prefs.formatMoney(saved.abs())} ${saved >= 0 ? 'saved' : 'overspent'}', hint: AnalyticsService.savingsHint(rate))),
            ]),
          if (hasIncome) const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _tile('Average per day', prefs.formatMoney(perDay), null, note: 'over $elapsed ${elapsed == 1 ? 'day' : 'days'}')),
            const SizedBox(width: 10),
            Expanded(
              child: _tile(
                'Biggest expense',
                biggest == null ? '—' : prefs.formatMoney(biggest.amount),
                null,
                note: biggest == null ? 'None on this phone' : (biggest.description.isEmpty ? capitalize(biggest.categoryKey) : biggest.description),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          if (unusual.isNotEmpty) ...[
            FlowCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Unusual spending', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                for (final k in unusual.take(3))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Icon(Icons.trending_up, size: 18, color: AppTheme.warningColor),
                      const SizedBox(width: 10),
                      Expanded(child: Text('${capitalize(k)} is ${prefs.formatMoney(cats[k]!)}, up from ${prefs.formatMoney(prevCats[k]!)} ${_vs[_period]}.', style: theme.textTheme.bodyMedium)),
                    ]),
                  ),
              ]),
            ),
            const SizedBox(height: 12),
          ],
          if (_accounts.isNotEmpty) ...[
            FlowCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Account balances', style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                for (final a in _accounts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Expanded(child: Text('${a['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                      const SizedBox(width: 8),
                      Text(prefs.formatMoney(_num(a['balance'])), style: AppTheme.amount(context, size: 14)),
                    ]),
                  ),
              ]),
            ),
            const SizedBox(height: 12),
          ],
          FlowCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Where it went', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              if (shares.isEmpty) Text('No spending in this period.', style: theme.textTheme.bodySmall),
              for (final s in shares) _categoryRow(s, spent, prefs, _compare && canCompare ? prevCats : null),
            ]),
          ),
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
                      const Icon(Icons.lightbulb_outline, size: 18, color: AppTheme.warningColor),
                      const SizedBox(width: 10),
                      Expanded(child: Text('${t['message'] ?? t['title'] ?? ''}', style: theme.textTheme.bodyMedium)),
                    ]),
                  ),
              ]),
            ),
          ],
        ],
      ],
    );
  }

  Widget _legend(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text(t, style: Theme.of(context).textTheme.bodySmall),
      ]);

  Widget _categoryRow(CategoryShare s, double total, PreferencesService prefs, Map<String, double>? prevCats) {
    final theme = Theme.of(context);
    final key = s.key;
    final v = catVisual(key ?? 'other');
    final pct = total <= 0 ? 0.0 : s.total / total;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        IconTile(icon: key == null ? Icons.more_horiz : v.icon, color: key == null ? AppTheme.otherColor : v.color, size: 34),
        const SizedBox(width: 12),
        Expanded(
          child: Column(children: [
            Row(children: [
              Expanded(child: Text(key == null ? 'Other' : capitalize(key), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
              const SizedBox(width: 8),
              Text(prefs.formatMoney(s.total), style: AppTheme.amount(context, size: 14)),
              SizedBox(width: 44, child: Text('${(pct * 100).round()}%', textAlign: TextAlign.right, style: theme.textTheme.bodySmall)),
            ]),
            const SizedBox(height: 6),
            FlowBar(value: pct, color: key == null ? AppTheme.otherColor : v.color),
            if (prevCats != null && key != null)
              Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(top: 4), child: SpendDelta(AnalyticsService.deltaPercent(s.total, prevCats[key] ?? 0), _vs[_period]!))),
          ]),
        ),
      ]),
    );
    return key == null ? row : InkWell(borderRadius: BorderRadius.circular(12), onTap: () => _openActivity(key), child: row);
  }

  Widget _tile(String label, String value, Color? color, {String? note, Widget? delta, String? hint}) => FlowCard(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: AppTheme.amount(context, size: 18, color: color))),
          if (note != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)),
          if (hint != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(hint, style: Theme.of(context).textTheme.bodySmall)),
          if (delta != null) Padding(padding: const EdgeInsets.only(top: 6), child: delta),
        ]),
      );
}
