import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/api_client.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../core/services/sync_service.dart';
import '../../widgets/ui.dart';

/// Home: this month at a glance (spent vs budget, trend, categories, latest).
class DashboardScreen extends StatefulWidget {
  /// Opens the Insight tab (set by the shell).
  final VoidCallback? onSeeAll;
  const DashboardScreen({super.key, this.onSeeAll});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  Map<String, dynamic>? _data;
  List<double> _daily = [];
  int _count = 0;
  double _largest = 0;
  String _largestTitle = '';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  double _num(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

  Future<void> _load({bool sync = false}) async {
    if (!mounted) return;
    setState(() {
      _loading = _data == null;
      _error = null;
    });
    try {
      if (sync) {
        await context.read<SyncService>().sync();
        if (!mounted) return;
      }
      final api = context.read<FinanceApi>();
      final repo = context.read<ExpenseRepository>();
      final now = DateTime.now();
      final dash = await api.dashboard();
      final month = await repo.getExpenses(startDate: DateTime(now.year, now.month, 1), endDate: DateTime(now.year, now.month + 1, 0));
      final daily = List<double>.filled(now.day, 0);
      var largest = 0.0, title = '';
      for (final e in month) {
        if (e.date.month == now.month && e.date.day <= now.day) daily[e.date.day - 1] += e.amount;
        if (e.amount > largest) {
          largest = e.amount;
          title = e.description;
        }
      }
      if (!mounted) return;
      setState(() {
        _data = dash;
        _daily = daily;
        _count = month.length;
        _largest = largest;
        _largestTitle = title;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : 'Could not load. Check your connection and pull down to retry.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final user = context.watch<AuthService>().currentUser;
    final theme = Theme.of(context);
    final now = DateTime.now();
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final daysLeft = daysInMonth - now.day;

    final d = _data;
    final spent = d == null ? 0.0 : _num(d['totalExpenses']);
    final usage = ((d?['budgetUsage'] as List?) ?? []).cast<Map<String, dynamic>>();
    final byCat = ((d?['spendingByCategory'] as List?) ?? []).cast<Map<String, dynamic>>();
    final catBudgets = usage.where((b) => b['category'] != null).toList();
    final overall = usage.where((b) => b['category'] == null).toList();
    final budgetTotal = catBudgets.isNotEmpty
        ? catBudgets.fold<double>(0, (s, b) => s + _num(b['amount']))
        : (overall.isNotEmpty ? _num(overall.first['amount']) : 0.0);
    // Compare like with like: spending on budgeted categories against those budgets.
    final budgetedSpent = catBudgets.isNotEmpty ? catBudgets.fold<double>(0, (s, b) => s + _num(b['spent'])) : spent;
    final pctUsed = budgetTotal > 0 ? (budgetedSpent / budgetTotal * 100).round() : 0;
    final avg = now.day > 0 ? spent / now.day : 0.0;
    final safe = daysLeft > 0 && budgetTotal > budgetedSpent ? (budgetTotal - budgetedSpent) / daysLeft : 0.0;
    final recent = ((d?['recentTransactions'] as List?) ?? []).cast<Map<String, dynamic>>().take(5).toList();
    final initials = user == null ? '' : '${user.firstName.isEmpty ? '' : user.firstName[0]}${user.lastName.isEmpty ? '' : user.lastName[0]}'.toUpperCase();

    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null && _data == null) {
      return RefreshIndicator(
        onRefresh: () => _load(sync: true),
        child: ListView(children: [
          const SizedBox(height: 140),
          Icon(Icons.cloud_off, size: 52, color: AppTheme.sub(context)),
          const SizedBox(height: 14),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 32), child: Text(_error!, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge)),
          const SizedBox(height: 16),
          Center(child: OutlinedButton(onPressed: () => _load(sync: true), child: const Text('Try again'))),
        ]),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _load(sync: true),
      child: ListView(padding: EdgeInsets.zero, children: [
        Stack(children: [
          GradientHeader(
            padding: EdgeInsets.fromLTRB(20, MediaQuery.of(context).padding.top + 14, 20, 56),
            child: Column(children: [
              Row(children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: Colors.white.withOpacity(0.22),
                  child: Text(initials, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                ),
                Expanded(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                      decoration: BoxDecoration(color: Colors.white.withOpacity(0.18), borderRadius: BorderRadius.circular(20)),
                      child: Text(DateFormat('MMMM yyyy').format(now), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14)),
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'Notifications',
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.of(context).pushNamed(AppRoutes.notifications),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(color: Colors.white.withOpacity(0.18), shape: BoxShape.circle),
                      child: const Icon(Icons.notifications_none, color: Colors.white),
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 26),
              const Text('Spent this month', style: TextStyle(color: Colors.white, fontSize: 15)),
              const SizedBox(height: 2),
              FittedBox(fit: BoxFit.scaleDown, child: Text(prefs.formatMoney(spent), style: AppTheme.amount(context, size: 46, color: Colors.white))),
              const SizedBox(height: 4),
              Text(
                budgetTotal > 0 ? '$pctUsed% of ${prefs.formatMoney(budgetTotal)} budget used • $daysLeft days left' : 'No budget set yet • $daysLeft days left',
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(color: Colors.white.withOpacity(0.16), borderRadius: BorderRadius.circular(18)),
                child: Row(children: [
                  _Stat(label: 'Daily average', value: prefs.formatMoney(avg.round()), sub: budgetTotal > 0 ? 'Safe: ${prefs.formatMoney(safe.round())}/day' : 'so far'),
                  Container(width: 1, height: 52, color: Colors.white.withOpacity(0.25)),
                  _Stat(label: 'Transactions', value: '$_count', sub: 'this month'),
                  Container(width: 1, height: 52, color: Colors.white.withOpacity(0.25)),
                  _Stat(label: 'Largest expense', value: prefs.formatMoney(_largest.round()), sub: _largestTitle.isEmpty ? '—' : _largestTitle),
                ]),
              ),
            ]),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              height: 28,
              decoration: BoxDecoration(
                color: theme.scaffoldBackgroundColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              ),
            ),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FlowCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Text('Spending Trend • ${DateFormat('MMMM').format(now)}', style: theme.textTheme.titleMedium),
                  Text('Peak ${prefs.formatMoney(_daily.isEmpty ? 0 : _daily.reduce((a, b) => a > b ? a : b).round())}/day', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.indigo)),
                ]),
                const SizedBox(height: 10),
                _daily.length < 2 ? SizedBox(height: 60, child: Center(child: Text('The chart appears after the 2nd day of the month.', style: theme.textTheme.bodySmall))) : TrendChart(values: _daily),
                const SizedBox(height: 6),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Text('${DateFormat('MMM').format(now)} 1', style: theme.textTheme.labelSmall),
                  Text('Today', style: theme.textTheme.labelSmall),
                ]),
              ]),
            ),
            const SizedBox(height: 20),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text('Categories', style: theme.textTheme.titleLarge),
              TextButton(onPressed: widget.onSeeAll, child: const Text('View all')),
            ]),
            if (catBudgets.isEmpty && byCat.isEmpty)
              FlowCard(child: Text('No spending yet this month.', style: theme.textTheme.bodySmall))
            else
              SizedBox(
                height: 132,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  children: [
                    if (catBudgets.isNotEmpty)
                      for (final b in catBudgets) _catCard(prefs, '${b['category']}', _num(b['spent']), _num(b['amount']))
                    else
                      for (final c in byCat) _catCard(prefs, '${c['category']}', _num(c['total']), 0),
                  ],
                ),
              ),
            const SizedBox(height: 20),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text('Latest', style: theme.textTheme.titleLarge),
              TextButton(onPressed: () => Navigator.of(context).pushNamed(AppRoutes.activity).then((_) => _load(sync: true)), child: const Text('View all')),
            ]),
            FlowCard(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: recent.isEmpty
                  ? Padding(padding: const EdgeInsets.symmetric(vertical: 20), child: Center(child: Text('Nothing yet. Tap + to add your first transaction.', style: theme.textTheme.bodySmall)))
                  : Column(children: [
                      for (var i = 0; i < recent.length; i++) _latestRow(prefs, recent[i], last: i == recent.length - 1),
                    ]),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _catCard(PreferencesService prefs, String name, double spent, double limit) {
    final v = catVisual(name);
    final pct = limit > 0 ? (spent / limit * 100).round() : 0;
    final hot = pct >= 85;
    return Container(
      width: 150,
      margin: const EdgeInsets.only(right: 12),
      child: FlowCard(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: v.color, shape: BoxShape.circle)),
            const SizedBox(width: 7),
            Expanded(child: Text(capitalize(name), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 8),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(prefs.formatMoney(spent.round()), style: AppTheme.amount(context, size: 21))),
          const SizedBox(height: 10),
          if (limit > 0) ...[
            FlowBar(value: spent / limit, color: hot ? AppTheme.money(context, income: false) : v.color, height: 6),
            const SizedBox(height: 6),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text('$pct%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: hot ? AppTheme.money(context, income: false) : AppTheme.indigo)),
              Flexible(child: Text('of ${prefs.formatMoney(limit.round())}', overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)),
            ]),
          ] else
            Text('No limit set', style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }

  Widget _latestRow(PreferencesService prefs, Map<String, dynamic> t, {required bool last}) {
    final income = t['type'] == 'income';
    final cat = '${t['category'] ?? 'other'}';
    final v = catVisual(cat);
    final desc = '${t['description'] ?? ''}'.trim();
    final date = DateTime.tryParse('${t['date']}');
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: AppTheme.rule(context)))),
      child: Row(children: [
        IconTile(icon: v.icon, color: v.color),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(desc.isEmpty ? capitalize(cat) : desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
            Text('${capitalize(cat)}${date == null ? '' : ' • ${prefs.formatDate(date)}'}', style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
        const SizedBox(width: 8),
        Text('${income ? '+' : '−'}${prefs.formatMoney(_num(t['amount']).abs())}',
            style: AppTheme.amount(context, size: 14.5, color: income ? AppTheme.money(context, income: true) : null)),
      ]),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label, value, sub;
  const _Stat({required this.label, required this.value, required this.sub});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Column(children: [
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
            const SizedBox(height: 4),
            FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: AppTheme.amount(context, size: 18, color: Colors.white, weight: FontWeight.w700))),
            const SizedBox(height: 2),
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11.5)),
          ]),
        ),
      );
}
