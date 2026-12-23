import 'package:flutter/services.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../core/services/sync_service.dart';
import '../../models/account_model.dart';
import '../../models/expense_model.dart';
import '../../core/services/account_cache.dart';
import '../../widgets/activity_widgets.dart';
import '../../widgets/ui.dart';

/// Every expense and income, grouped by day, with search, filters, sort and bulk actions.
class ActivityScreen extends StatefulWidget {
  final ActivityFilter initial;
  const ActivityScreen({super.key, this.initial = const ActivityFilter()});

  /// Route arguments: {category, type: expense|income, from, to} (dates as DateTime or ISO string).
  factory ActivityScreen.fromArgs(Object? args) {
    if (args is! Map) return const ActivityScreen();
    DateTime? d(Object? v) => v is DateTime ? v : (v is String ? DateTime.tryParse(v) : null);
    final cat = args['category'];
    final type = args['type'];
    return ActivityScreen(
      initial: ActivityFilter(
        categories: cat is String && cat.isNotEmpty ? {cat.toLowerCase()} : const {},
        type: type == 'income' || type == 'expense' || type == 'transfer' ? type as String : 'all',
        accounts: args['accountId'] is String ? {args['accountId'] as String} : const {},
        from: d(args['from']),
        to: d(args['to']),
      ),
    );
  }

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  List<Tx> _all = [];
  bool _loading = true;
  String? _error; // blocking: nothing could be loaded
  bool _incomeOffline = false;
  List<Account> _accounts = [];
  late ActivityFilter _filter = widget.initial;
  final _searchCtl = TextEditingController();
  Timer? _debounce;

  final Set<String> _selected = {};
  bool get _selecting => _selected.isNotEmpty;

  // Deleted rows are hidden at once and removed for real only when the Undo snackbar goes away.
  bool _disposed = false;
  final Set<String> _pending = {}, _committing = {};
  late final ExpenseRepository _repo;
  late final FinanceApi _api;
  late ScaffoldMessengerState _messenger;

  @override
  void initState() {
    super.initState();
    _repo = context.read<ExpenseRepository>();
    _api = context.read<FinanceApi>();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtl.dispose();
    // Leaving the screen closes the snackbar, which commits; this covers any that slipped through.
    _disposed = true;
    _commit(_pendingTx());
    super.dispose();
  }

  double _num(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

  Future<void> _load({bool sync = false}) async {
    setState(() {
      _loading = _all.isEmpty;
      _error = null;
    });
    if (sync) {
      try {
        await context.read<SyncService>().sync();
      } catch (_) {}
      if (!mounted) return;
    }
    try {
      final expenses = await _repo.getExpenses();
      var incomes = <Map<String, dynamic>>[];
      var offline = false;
      try {
        incomes = await _api.incomes();
      } catch (_) {
        offline = true;
      }
      var transfers = <Map<String, dynamic>>[];
      var transfersFailed = false;
      try {
        transfers = await _api.transfers();
      } catch (_) {
        transfersFailed = true; // also what happens before the server has accounts: just no transfer rows
      }
      final accounts = (await loadAccounts(_api)).accounts;
      final list = <Tx>[
        for (final e in expenses) Tx(e.id, false, e.amount, e.description, e.categoryKey, e.paymentMethod, e.date, null),
        for (final i in incomes)
          Tx('${i['id']}', true, _num(i['amount']), '${i['description'] ?? ''}', '${i['category'] ?? 'other'}', i['receivingMethod'] as String?,
              DateTime.tryParse('${i['date']}') ?? DateTime.now(), i,
              accountId: i['accountId'] as String?),
        for (final t in transfers)
          Tx('${t['id']}', false, _num(t['amount']), '${t['note'] ?? ''}', 'transfer', null, DateTime.tryParse('${t['date']}') ?? DateTime.now(), t,
              transfer: true, accountId: '${t['fromAccountId']}', toAccountId: '${t['toAccountId']}'),
      ];
      if (!mounted) return;
      setState(() {
        // Offline: keep income rows we already had instead of dropping them.
        final keep = [
          if (offline) ..._all.where((t) => t.income),
          if (transfersFailed) ..._all.where((t) => t.transfer), // keep the rows we already had
        ];
        _all = [...list, ...keep];
        _accounts = accounts;
        _incomeOffline = offline;
        _selected.removeWhere((k) => !_all.any((t) => t.key == k));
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

  List<Tx> _pendingTx() => _all.where((t) => _pending.contains(t.key)).toList();

  Future<void> _open(Tx t) async {
    await Navigator.of(context).pushNamed(
        t.transfer ? AppRoutes.editTransfer : (t.income ? AppRoutes.addIncome : AppRoutes.editExpense),
        arguments: t.transfer || t.income ? t.raw : t.id);
    if (mounted) _load();
  }

  // ---- delete with undo -------------------------------------------------------------------

  void _softDelete(List<Tx> items) {
    if (items.isEmpty) return;
    setState(() {
      _pending.addAll(items.map((t) => t.key));
      _selected.clear();
    });
    _messenger.hideCurrentSnackBar();
    _messenger
        .showSnackBar(SnackBar(
          content: Text(items.length == 1 ? 'Deleted "${items.first.title}"' : 'Deleted ${items.length} items'),
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              if (mounted) setState(() => _pending.removeAll(items.map((t) => t.key)));
            },
          ),
        ))
        .closed
        .then((reason) {
      if (reason != SnackBarClosedReason.action) _commit(items);
    });
  }

  Future<void> _commit(List<Tx> items) async {
    final failed = <Tx>[];
    // Claim each row once (snackbar close and dispose can both call this); skip undone ones.
    final todo = items.where((t) => _pending.contains(t.key) && _committing.add(t.key)).toList();
    for (final t in todo) {
      try {
        if (t.transfer) {
          await _api.deleteTransfer(t.id);
        } else if (t.income) {
          await _api.deleteIncome(t.id);
        } else {
          final ok = await _repo.deleteExpense(t.id);
          if (!ok) throw Exception('not deleted');
        }
      } catch (_) {
        failed.add(t);
      }
    }
    _pending.removeAll(todo.map((t) => t.key));
    _committing.removeAll(todo.map((t) => t.key));
    if (failed.isNotEmpty) {
      _messenger.showSnackBar(SnackBar(
          content: Text(failed.any((t) => t.income || t.transfer)
              ? 'Could not delete ${failed.any((t) => t.transfer) ? 'the transfer' : 'income'} while offline. It is back in your list.'
              : 'Could not delete ${failed.length == 1 ? 'it' : 'some items'}. It is back in your list.')));
    }
    if (mounted && !_disposed) {
      if (failed.isNotEmpty) {
        setState(() {});
      } else {
        setState(() => _all.removeWhere((t) => todo.any((x) => x.key == t.key)));
      }
    }
  }

  Future<void> _bulkDelete() async {
    final items = _all.where((t) => _selected.contains(t.key)).toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${items.length} ${items.length == 1 ? 'item' : 'items'}?'),
        content: const Text('You can undo for a few seconds afterwards.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep them')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Delete', style: TextStyle(color: AppTheme.money(c, income: false)))),
        ],
      ),
    );
    if (ok == true && mounted) _softDelete(items);
  }

  // ---- duplicate --------------------------------------------------------------------------

  Future<void> _duplicate(Tx t) async {
    final today = dayOf(DateTime.now());
    try {
      if (t.transfer) {
        await _api.createTransfer(
          fromAccountId: t.accountId!,
          toAccountId: t.toAccountId!,
          amount: t.amount,
          date: today,
          note: t.title,
        );
      } else if (t.income) {
        await _api.createIncome(
          amount: t.amount,
          description: t.title,
          category: t.category,
          date: today,
          receivingMethod: t.method,
          note: (t.raw?['note'] as String?),
          accountId: t.accountId,
        );
      } else {
        final (cat, custom) = Expense.parseCategory(t.category);
        final src = await _repo.getExpenseById(t.id);
        final saved = await _repo.createExpense(Expense(
          id: '',
          amount: t.amount,
          description: t.title,
          category: cat,
          customCategory: custom,
          date: today,
          paymentMethod: t.method,
          note: src?.note,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ));
        if (saved == null) throw Exception('not saved');
      }
      if (!mounted) return;
      _messenger.hideCurrentSnackBar();
      _messenger.showSnackBar(SnackBar(content: Text('Duplicated "${t.title}" with today\'s date')));
      _load();
    } catch (_) {
      if (mounted) _messenger.showSnackBar(const SnackBar(content: Text('Could not duplicate. Check your connection and try again.')));
    }
  }

  // ---- filters ----------------------------------------------------------------------------

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _filter = _filter.copyWith(query: v));
    });
  }

  Future<void> _openFilters() async {
    final cats = {for (final t in _all) t.category.toLowerCase(), ..._filter.categories}.toList()..sort();
    final methods = {for (final t in _all) if ((t.method ?? '').isNotEmpty) t.method!.toLowerCase(), ..._filter.methods}.toList()..sort();
    final r = await showActivityFilterSheet(context,
        initial: _filter,
        categories: cats,
        methods: methods,
        accounts: [for (final a in _accounts) (a.id, a.archived ? '${a.name} (archived)' : a.name)]);
    if (r != null && mounted) setState(() => _filter = r);
  }

  void _clearAll() {
    _searchCtl.clear();
    setState(() => _filter = _filter.cleared());
  }

  String _dayLabel(DateTime d, PreferencesService prefs) {
    final today = dayOf(DateTime.now());
    if (d == today) return 'Today';
    if (d == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return prefs.formatDate(d);
  }

  String _accName(String? id) => accountById(_accounts, id)?.name ?? 'Deleted account';

  List<(String, VoidCallback)> _chips(PreferencesService prefs) {
    final f = _filter;
    return [
      if (f.type != 'all') (capitalize(f.type), () => setState(() => _filter = f.copyWith(type: 'all'))),
      for (final id in f.accounts) (_accName(id), () => setState(() => _filter = f.copyWith(accounts: {...f.accounts}..remove(id)))),
      for (final c in f.categories) (capitalize(c), () => setState(() => _filter = f.copyWith(categories: {...f.categories}..remove(c)))),
      for (final m in f.methods) (capitalize(m), () => setState(() => _filter = f.copyWith(methods: {...f.methods}..remove(m)))),
      if (f.hasDate) ('${f.from == null ? '…' : prefs.formatDate(f.from!)} – ${f.to == null ? '…' : prefs.formatDate(f.to!)}', () => setState(() => _filter = f.copyWith(from: null, to: null))),
      if (f.hasAmount)
        (
          '${f.minAmount == null ? '' : '≥ ${prefs.formatMoney(f.minAmount!)}'}${f.minAmount != null && f.maxAmount != null ? '  ' : ''}${f.maxAmount == null ? '' : '≤ ${prefs.formatMoney(f.maxAmount!)}'}',
          () => setState(() => _filter = f.copyWith(minAmount: null, maxAmount: null))
        ),
    ];
  }

  // ---- build ------------------------------------------------------------------------------

  PreferredSizeWidget _appBar() {
    if (_selecting) {
      final visible = applyFilter(_all.where((t) => !_pending.contains(t.key)).toList(), _filter);
      return AppBar(
        leading: IconButton(tooltip: 'Cancel selection', icon: const Icon(Icons.close), onPressed: () => setState(_selected.clear)),
        title: Text('${_selected.length} selected'),
        actions: [
          IconButton(tooltip: 'Select all', icon: const Icon(Icons.select_all), onPressed: () => setState(() => _selected.addAll(visible.map((t) => t.key)))),
          if (_selected.length == 1)
            IconButton(
              tooltip: 'Duplicate',
              icon: const Icon(Icons.copy_outlined),
              onPressed: () {
                final t = _all.firstWhere((t) => t.key == _selected.first);
                setState(_selected.clear);
                _duplicate(t);
              },
            ),
          IconButton(tooltip: 'Delete selected', icon: const Icon(Icons.delete_outline), onPressed: _bulkDelete),
        ],
      );
    }
    return AppBar(
      title: const Text('All activity'),
      actions: [
        PopupMenuButton<ActivitySort>(
          tooltip: 'Sort',
          icon: const Icon(Icons.sort),
          initialValue: _filter.sort,
          onSelected: (s) => setState(() => _filter = _filter.copyWith(sort: s)),
          itemBuilder: (_) => const [
            PopupMenuItem(value: ActivitySort.newest, child: Text('Newest first')),
            PopupMenuItem(value: ActivitySort.oldest, child: Text('Oldest first')),
            PopupMenuItem(value: ActivitySort.largest, child: Text('Largest first')),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final theme = Theme.of(context);
    final base = _all.where((t) => !_pending.contains(t.key)).toList();
    final shown = applyFilter(base, _filter);
    final chips = _chips(prefs);
    final badge = _filter.activeCount;

    // Flattened rows (day header or transaction) so ListView.builder only builds what is on screen.
    final items = <Object>[];
    if (_filter.sort == ActivitySort.largest) {
      items.addAll(shown);
    } else {
      DateTime? day;
      for (final t in shown) {
        final d = dayOf(t.date);
        if (d != day) {
          day = d;
          items.add(d);
        }
        items.add(t);
      }
    }

    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_selected.clear);
      },
      child: Scaffold(
        appBar: _appBar(),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Row(children: [
              Expanded(
                child: TextField(inputFormatters: [LengthLimitingTextInputFormatter(100)],
                  controller: _searchCtl,
                  onChanged: _onSearch,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search note, category or payment',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    suffixIcon: _searchCtl.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _searchCtl.clear();
                              _debounce?.cancel();
                              setState(() => _filter = _filter.copyWith(query: ''));
                            },
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Filters',
                onPressed: _loading ? null : _openFilters,
                icon: Badge(isLabelVisible: badge > 0, label: Text('$badge'), child: const Icon(Icons.tune)),
              ),
            ]),
          ),
          if (chips.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final c in chips) Padding(padding: const EdgeInsets.only(right: 8), child: InputChip(label: Text(c.$1), onDeleted: c.$2, deleteButtonTooltipMessage: 'Remove filter')),
                  TextButton(onPressed: _clearAll, child: const Text('Clear all')),
                ],
              ),
            ),
          if (_incomeOffline && !_loading)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Row(children: [
                Icon(Icons.cloud_off, size: 16, color: AppTheme.sub(context)),
                const SizedBox(width: 6),
                Expanded(child: Text('Offline: income may be missing or out of date.', style: theme.textTheme.bodySmall)),
                TextButton(onPressed: () => _load(), child: const Text('Retry')),
              ]),
            ),
          if (!_loading && _error == null && _all.isNotEmpty)
            Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 4), child: ActivitySummaryBar(s: summarize(shown), fmt: prefs.formatMoney)),
          Expanded(
            child: _loading
                ? const ActivitySkeleton()
                : RefreshIndicator(
                    onRefresh: () => _load(sync: true),
                    child: _error != null && _all.isEmpty
                        ? _message(Icons.cloud_off, 'Something went wrong', _error!, 'Try again', () => _load(sync: true))
                        : _all.isEmpty
                            ? _message(Icons.receipt_long_outlined, 'No transactions yet', 'Add your first expense or income and it will show up here.', 'Add transaction', () async {
                                await Navigator.of(context).pushNamed(AppRoutes.addExpense);
                                if (mounted) _load(sync: true);
                              })
                            : shown.isEmpty
                                ? _message(Icons.search_off, 'No matches', 'Nothing fits these filters. Try removing one.', 'Clear filters', _clearAll)
                                : ListView.builder(
                                    physics: const AlwaysScrollableScrollPhysics(),
                                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                                    itemCount: items.length,
                                    itemBuilder: (_, i) {
                                      final it = items[i];
                                      if (it is DateTime) return _header(it, shown, prefs);
                                      final t = it as Tx;
                                      final prevIsRow = i > 0 && items[i - 1] is Tx && _filter.sort != ActivitySort.largest;
                                      final nextIsRow = i + 1 < items.length && items[i + 1] is Tx && _filter.sort != ActivitySort.largest;
                                      final grouped = _filter.sort != ActivitySort.largest;
                                      return _row(t, prefs, first: !grouped || !prevIsRow, last: !grouped || !nextIsRow);
                                    },
                                  ),
                  ),
          ),
        ]),
      ),
    );
  }

  /// Scrollable (so pull-to-refresh works) centred message with one action.
  Widget _message(IconData icon, String title, String body, String action, VoidCallback onTap) => LayoutBuilder(
        builder: (context, c) => ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
          SizedBox(
            height: c.maxHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 52, color: AppTheme.sub(context)),
                const SizedBox(height: 14),
                Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(body, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 16),
                FilledButton(onPressed: onTap, child: Text(action)),
              ]),
            ),
          ),
        ]),
      );

  Widget _header(DateTime d, List<Tx> shown, PreferencesService prefs) {
    final net = shown.where((t) => dayOf(t.date) == d).fold<double>(0, (s, t) => s + (t.transfer ? 0 : (t.income ? t.amount : -t.amount)));
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 14, 2, 8),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(_dayLabel(d, prefs), style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        Text(signedMoney(net, prefs.formatMoney), style: Theme.of(context).textTheme.titleSmall),
      ]),
    );
  }

  Widget _row(Tx t, PreferencesService prefs, {required bool first, required bool last}) {
    final v = t.transfer ? const CatVisual(Icons.swap_horiz, AppTheme.otherColor) : catVisual(t.category);
    final sel = _selected.contains(t.key);
    const r = Radius.circular(20);
    final radius = BorderRadius.vertical(top: first ? r : Radius.zero, bottom: last ? r : Radius.zero);
    final body = Material(
      color: sel ? AppTheme.indigo.withOpacity(0.12) : AppTheme.card(context),
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: () => _selecting ? setState(() => sel ? _selected.remove(t.key) : _selected.add(t.key)) : _open(t),
        onLongPress: () => setState(() => _selected.add(t.key)),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: AppTheme.rule(context)))),
          child: Row(children: [
            if (_selecting) Padding(padding: const EdgeInsets.only(right: 10), child: Icon(sel ? Icons.check_circle : Icons.circle_outlined, color: sel ? AppTheme.indigo : AppTheme.sub(context))),
            IconTile(icon: v.icon, color: v.color, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.title.isEmpty ? (t.transfer ? 'Transfer' : capitalize(t.category)) : t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                Text(
                    t.transfer
                        ? '${_accName(t.accountId)} → ${_accName(t.toAccountId)}'
                        : '${capitalize(t.category)}${t.method == null || t.method!.isEmpty ? '' : ' • ${capitalize(t.method!)}'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
            const SizedBox(width: 8),
            Text('${t.transfer ? '' : (t.income ? '+' : '−')}${prefs.formatMoney(t.amount)}',
                style: AppTheme.amount(context, size: 14.5, color: t.transfer ? AppTheme.sub(context) : (t.income ? AppTheme.money(context, income: true) : null))),
          ]),
        ),
      ),
    );
    if (_selecting) return body;
    return ClipRRect(
      borderRadius: radius,
      child: Dismissible(
        key: ValueKey(t.key),
        background: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.only(left: 20),
          color: AppTheme.indigo,
          child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.copy_outlined, color: Colors.white), SizedBox(width: 8), Text('Duplicate', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600))]),
        ),
        secondaryBackground: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          color: AppTheme.errorColor,
          child: const Icon(Icons.delete_outline, color: Colors.white),
        ),
        confirmDismiss: (dir) async {
          if (dir == DismissDirection.startToEnd) {
            _duplicate(t);
            return false; // the row stays where it is
          }
          return true;
        },
        onDismissed: (_) => _softDelete([t]),
        child: body,
      ),
    );
  }
}
