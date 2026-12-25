import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../voice/voice_inbox.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/repositories/budget_repository.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/repositories/income_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/analytics_service.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../core/services/sync_service.dart' show SyncStatus;
import '../../models/account_model.dart';
import '../../widgets/account_widgets.dart';
import '../../widgets/sync_chip.dart';
import '../../widgets/ui.dart';

/// Home: this month at a glance (spent vs budget, trend, categories, latest).
/// 'Today', 'Yesterday', '12 Nov' (this year) or the user's own date format for other years.
String friendlyDay(DateTime d, DateTime now, String Function(DateTime) formatOther) {
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return d.year == now.year ? DateFormat('d MMM').format(d) : formatOther(d);
}

class DashboardScreen extends StatefulWidget {
  /// Opens the Insight tab (set by the shell).
  final VoidCallback? onSeeAll;
  const DashboardScreen({super.key, this.onSeeAll});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> with LocalDataRefresh {
  Map<String, dynamic>? _data;
  List<double> _daily = [];
  int _count = 0;
  double _largest = 0;
  String _largestTitle = '';
  bool _loading = true;
  bool _unread = false;
  List<Account>? _accounts;
  String? _error;
  // First day of the month being shown; never later than the current month.
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  int _gen = 0; // drops answers from a month the user already navigated away from

  bool get _isCurrent {
    final n = DateTime.now();
    return _month.year == n.year && _month.month == n.month;
  }

  void _shift(int by) {
    final next = DateTime(_month.year, _month.month + by);
    final n = DateTime.now();
    if (next.isAfter(DateTime(n.year, n.month))) return;
    setState(() {
      _month = next;
      _data = null; // skeleton while the new month loads
    });
    _load();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  double _num(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

  @override
  Future<void> reloadLocal() => _load();

  /// Home is computed from the phone: it never waits for the network. [sync] only nudges the sync engine.
  Future<void> _load({bool sync = false}) async {
    if (!mounted) return;
    final gen = ++_gen;
    if (sync) engineOf(context)?.syncNow(); // not awaited: pulled data arrives through dataVersion
    if (_data == null && !_loading) setState(() => _loading = true);
    try {
      final repo = context.read<ExpenseRepository>();
      final incomes = context.read<IncomeRepository>();
      final budgets = context.read<BudgetRepository>();
      final accountsRepo = context.read<AccountRepository>();
      final first = _month, last = DateTime(_month.year, _month.month + 1, 0);
      final month = await repo.getExpenses(startDate: first, endDate: last);
      final monthIncome = await incomes.getIncomes(startDate: first, endDate: last);
      final monthBudgets = await budgets.getBudgets(month: first.month, year: first.year);
      final dash = AnalyticsService.localDashboard(month, monthIncome, monthBudgets);
      final accounts = await accountsRepo.getAccounts();
      final shownDays = _isCurrent ? DateTime.now().day : last.day;
      final daily = List<double>.filled(shownDays, 0);
      var largest = 0.0, title = '';
      for (final e in month) {
        if (e.date.month == first.month && e.date.day <= shownDays) daily[e.date.day - 1] += e.amount;
        if (e.amount > largest) {
          largest = e.amount;
          title = e.description;
        }
      }
      if (!mounted || gen != _gen) return;
      setState(() {
        _accounts = accounts;
        _data = dash;
        _daily = daily;
        _count = month.length;
        _largest = largest;
        _largestTitle = title;
        _error = null;
        _loading = false;
      });
      if (_isCurrent) _checkUnread(gen);
    } catch (_) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _error = 'Could not load. Pull down to retry.';
        _loading = false;
      });
    }
  }

  /// Notifications live on the server only (D15): best effort, silent when offline, never blocks Home.
  DateTime? _unreadAt;
  Future<void> _checkUnread(int gen) async {
    final now = DateTime.now();
    if (_unreadAt != null && now.difference(_unreadAt!) < const Duration(minutes: 1)) return; // local writes reload often
    _unreadAt = now;
    try {
      final unread = (await context.read<FinanceApi>().notifications(unreadOnly: true)).isNotEmpty;
      if (mounted && gen == _gen && unread != _unread) setState(() => _unread = unread);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final user = context.watch<AuthService>().currentUser;
    final theme = Theme.of(context);
    final now = DateTime.now();
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final elapsed = _isCurrent ? now.day : daysInMonth;
    final daysLeft = _isCurrent ? daysInMonth - now.day : 0;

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
    final avg = spent / elapsed;
    final safe = daysLeft > 0 && budgetTotal > budgetedSpent ? (budgetTotal - budgetedSpent) / daysLeft : 0.0;
    final recent = ((d?['recentTransactions'] as List?) ?? []).cast<Map<String, dynamic>>().take(5).toList();
    final initials = user == null ? '' : '${user.firstName.isEmpty ? '' : user.firstName[0]}${user.lastName.isEmpty ? '' : user.lastName[0]}'.toUpperCase();

    if (_loading || (_data == null && _error == null)) return const _HomeSkeleton();
    if (_error != null && _data == null) {
      return RefreshIndicator(
        onRefresh: () => _load(sync: true),
        child: ListView(children: [
          SafeArea(bottom: false, child: Padding(padding: const EdgeInsets.only(top: 12), child: Center(child: _monthPill(Theme.of(context).colorScheme.onSurface)))),
          const SizedBox(height: 100),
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
                Semantics(
                  button: true,
                  label: 'Open your profile',
                  excludeSemantics: true,
                  child: InkWell(
                    key: const ValueKey('home_avatar'),
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.of(context).pushNamed(AppRoutes.me),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: CircleAvatar(
                          radius: 22,
                          backgroundColor: Colors.white.withOpacity(0.22),
                          child: Text(initials, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: _monthPill(Colors.white, filled: true),
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'Notifications',
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.of(context).pushNamed(AppRoutes.notifications).then((_) => _load()),
                    child: Stack(children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(color: Colors.white.withOpacity(0.18), shape: BoxShape.circle),
                        child: const Icon(Icons.notifications_none, color: Colors.white),
                      ),
                      if (_unread)
                        Positioned(
                          top: 9,
                          right: 11,
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(color: const Color(0xFFFFB020), shape: BoxShape.circle, border: Border.all(color: const Color(0xFF5A5BE4), width: 2)),
                          ),
                        ),
                    ]),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              const SyncChip(onDark: true),
              const SizedBox(height: 14),
              Text(_isCurrent ? 'Spent this month' : 'Spent in ${DateFormat('MMMM').format(_month)}', style: const TextStyle(color: Colors.white, fontSize: 15)),
              const SizedBox(height: 2),
              FittedBox(fit: BoxFit.scaleDown, child: Text(prefs.formatMoney(spent), style: AppTheme.amount(context, size: 46, color: Colors.white))),
              const SizedBox(height: 4),
              Text(
                '${budgetTotal > 0 ? '$pctUsed% of ${prefs.formatMoney(budgetTotal)} budget used' : 'No budget set'}${_isCurrent ? ' • $daysLeft days left' : ''}',
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(color: Colors.white.withOpacity(0.16), borderRadius: BorderRadius.circular(18)),
                child: Row(children: [
                  _Stat(label: 'Daily average', value: prefs.formatMoney(avg.round()), sub: budgetTotal > 0 && _isCurrent ? 'Safe: ${prefs.formatMoney(safe.round())}/day' : (_isCurrent ? 'so far' : 'for the month')),
                  Container(width: 1, height: 52, color: Colors.white.withOpacity(0.25)),
                  _Stat(label: 'Expenses', value: '$_count', sub: _isCurrent ? 'this month' : 'that month'),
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
            if (_isCurrent && _count == 0 && recent.isEmpty && byCat.isEmpty && usage.isEmpty && (_accounts ?? const []).isEmpty) ...[
              _emptyOrSettingUp(theme),
              const SizedBox(height: 16),
            ],
            const VoiceInboxBanner(),
            _accountsCard(prefs, theme),
            const SizedBox(height: 16),
            FlowCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Flexible(child: Text('Spending Trend • ${DateFormat('MMMM').format(_month)}', overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium)),
                  Text('Peak ${prefs.formatMoney(_daily.isEmpty ? 0 : _daily.reduce((a, b) => a > b ? a : b).round())}/day', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.indigo)),
                ]),
                const SizedBox(height: 10),
                _daily.length < 2 ? SizedBox(height: 60, child: Center(child: Text('The chart appears after the 2nd day of the month.', style: theme.textTheme.bodySmall))) : TrendChart(values: _daily),
                const SizedBox(height: 6),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Text('${DateFormat('MMM').format(_month)} 1', style: theme.textTheme.labelSmall),
                  Text(_isCurrent ? 'Today' : '${DateFormat('MMM').format(_month)} $daysInMonth', style: theme.textTheme.labelSmall),
                ]),
              ]),
            ),
            const SizedBox(height: 20),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Flexible(child: Text('Categories', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge)),
              TextButton(onPressed: widget.onSeeAll, child: const Text('View all')),
            ]),
            if (catBudgets.isEmpty && byCat.isEmpty)
              FlowCard(child: Text(_isCurrent ? 'No spending yet this month.' : 'No spending recorded in ${DateFormat('MMMM').format(_month)}.', style: theme.textTheme.bodySmall))
            else
              SizedBox(
                height: MediaQuery.textScalerOf(context).scale(132), // grows with the font size so cards never overflow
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
              Flexible(child: Text('Latest', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge)),
              TextButton(onPressed: () => _openActivity(), child: const Text('View all')),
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

  Future<void> _openAccounts() async {
    await Navigator.of(context).pushNamed(AppRoutes.accounts);
    if (mounted) _load();
  }

  /// Net worth plus the top accounts, or a prompt to add the first one.
  Widget _accountsCard(PreferencesService prefs, ThemeData theme) {
    final active = activeAccounts(_accounts ?? const []);
    if (active.isEmpty) {
      return FlowCard(
        key: const ValueKey('accounts_prompt'),
        onTap: _openAccounts,
        child: Row(children: [
          const IconTile(icon: Icons.account_balance_wallet_outlined, color: AppTheme.indigo),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Add an account', style: theme.textTheme.titleMedium),
              Text('Track cash, bank and wallet balances.', style: theme.textTheme.bodySmall),
            ]),
          ),
          const Icon(Icons.chevron_right),
        ]),
      );
    }
    final top = [...active]..sort((a, b) => b.balance.compareTo(a.balance));
    return FlowCard(
      key: const ValueKey('accounts_card'),
      onTap: _openAccounts,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Accounts', style: theme.textTheme.titleMedium)),
          const Text('See all', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.indigo)),
        ]),
        const SizedBox(height: 4),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(prefs.formatMoney(netWorth(active)), style: AppTheme.amount(context, size: 26))),
        Text('Net worth', style: theme.textTheme.bodySmall),
        const SizedBox(height: 10),
        for (final a in top.take(3))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Icon(accountVisual(a.type).icon, size: 18, color: accountVisual(a.type).color),
              const SizedBox(width: 8),
              Expanded(child: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 8),
              Text(prefs.formatMoney(a.balance), style: AppTheme.amount(context, size: 14)),
            ]),
          ),
        if (active.length > 3) Text('+${active.length - 3} more', style: theme.textTheme.bodySmall),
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
        onTap: () => _openActivity(category: name, type: 'expense', month: true),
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
    final title = desc.isEmpty || desc.toLowerCase() == cat.toLowerCase() ? capitalize(cat) : desc;
    final account = accountById(_accounts ?? const [], t['accountId'] as String?)?.name;
    final sub = [capitalize(cat), if (date != null) friendlyDay(date, DateTime.now(), prefs.formatDate), if (account != null && account.isNotEmpty) account].join(' · ');
    return InkWell(
      onTap: () => _editRecent(t),
      child: Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: AppTheme.rule(context)))),
      child: Row(children: [
        IconTile(icon: v.icon, color: v.color),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
        const SizedBox(width: 8),
        Text('${income ? '+' : '−'}${prefs.formatMoney(_num(t['amount']).abs())}',
            style: AppTheme.amount(context, size: 14.5, color: income ? AppTheme.money(context, income: true) : null)),
      ]),
    ));
  }

  Widget _monthPill(Color fg, {bool filled = false}) {
    final label = DateFormat('MMMM yyyy').format(_month);
    Widget arrow(IconData i, String tip, VoidCallback? onTap) => IconButton(
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          icon: Icon(i, color: onTap == null ? fg.withOpacity(0.35) : fg, size: 22),
          onPressed: onTap,
        );
    return Container(
      decoration: filled ? BoxDecoration(color: Colors.white.withOpacity(0.18), borderRadius: BorderRadius.circular(24)) : null,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        arrow(Icons.chevron_left, 'Previous month', () => _shift(-1)),
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 14))),
        arrow(Icons.chevron_right, 'Next month', _isCurrent ? null : () => _shift(1)),
      ]),
    );
  }

  /// Opens Activity pre-filtered; refreshes Home when the user comes back.
  Future<void> _openActivity({String? category, String? type, bool month = false}) async {
    final inMonth = month || !_isCurrent;
    await Navigator.of(context).pushNamed(AppRoutes.activity, arguments: {
      if (category != null) 'category': category,
      if (type != null) 'type': type,
      if (inMonth) 'from': _month,
      if (inMonth) 'to': DateTime(_month.year, _month.month + 1, 0),
    });
    if (mounted) _load(sync: true);
  }

  Future<void> _editRecent(Map<String, dynamic> t) async {
    if (t['id'] == null) return _openActivity();
    final id = '${t['id']}';
    if (t['type'] == 'income') {
      final inc = await context.read<IncomeRepository>().getIncomeById(id);
      if (inc == null || !mounted) return _load();
      await Navigator.of(context).pushNamed(AppRoutes.addIncome, arguments: inc.toJson());
    } else {
      await Navigator.of(context).pushNamed(AppRoutes.editExpense, arguments: id);
    }
    if (mounted) _load(sync: true);
  }

  /// First sync on a new device: local data is still arriving, so say that instead of "welcome, add something".
  Widget _emptyOrSettingUp(ThemeData theme) {
    final engine = engineOf(context);
    if (engine == null) return _welcome(theme);
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: engine.status,
      builder: (context, s, _) => s.initialSyncing
          ? FlowCard(
              key: const ValueKey('setting_up'),
              child: Row(children: [
                const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Setting up your data', style: theme.textTheme.titleMedium),
                    Text('Bringing your accounts and transactions to this phone. This only happens once.', style: theme.textTheme.bodySmall),
                  ]),
                ),
              ]),
            )
          : _welcome(theme),
    );
  }

  Widget _welcome(ThemeData theme) {
    Widget step(int n, String title, String sub, VoidCallback go) => InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: go,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              CircleAvatar(radius: 15, backgroundColor: AppTheme.indigo.withOpacity(0.12), child: Text('$n', style: const TextStyle(color: AppTheme.indigo, fontWeight: FontWeight.w800))),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                  Text(sub, style: theme.textTheme.bodySmall),
                ]),
              ),
              Icon(Icons.chevron_right, color: AppTheme.sub(context)),
            ]),
          ),
        );
    Future<void> go(String route) async {
      await Navigator.of(context).pushNamed(route);
      if (mounted) _load(sync: true);
    }

    return FlowCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Welcome to Flowance', style: theme.textTheme.titleLarge),
        const SizedBox(height: 4),
        Text('Three quick steps to see where your money goes.', style: theme.textTheme.bodySmall),
        const SizedBox(height: 6),
        step(1, 'Add your first transaction', 'Takes about ten seconds', () => go(AppRoutes.addExpense)),
        step(2, 'Set a monthly budget', 'Get alerts before you overspend', () => go(AppRoutes.createBudget)),
        step(3, 'Create a savings goal', 'Save towards something that matters', () => go(AppRoutes.createSavingGoal)),
      ]),
    );
  }
}

/// Placeholder shaped like Home while the first load runs.
class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = AppTheme.track(context);
    Widget box(double h) => Container(height: h, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(20)));
    return ListView(physics: const NeverScrollableScrollPhysics(), padding: EdgeInsets.zero, children: [
      GradientHeader(
        padding: EdgeInsets.fromLTRB(20, MediaQuery.of(context).padding.top + 14, 20, 56),
        child: Column(children: [
          const SizedBox(height: 70),
          Container(height: 46, width: 200, decoration: BoxDecoration(color: Colors.white.withOpacity(0.2), borderRadius: BorderRadius.circular(12))),
          const SizedBox(height: 20),
          Container(height: 80, decoration: BoxDecoration(color: Colors.white.withOpacity(0.16), borderRadius: BorderRadius.circular(18))),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(children: [box(150), const SizedBox(height: 20), box(120), const SizedBox(height: 20), box(200)]),
      ),
    ]);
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
