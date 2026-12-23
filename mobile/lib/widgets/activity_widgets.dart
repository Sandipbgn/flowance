import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import '../core/constants/app_theme.dart';
import 'ui.dart';

/// One expense or income row in the Activity list.
class Tx {
  final String id;
  final bool income;
  final double amount;
  final String title;
  final String category;
  final String? method;
  final DateTime date;
  final Map<String, dynamic>? raw; // income / transfer JSON, used to edit/duplicate
  final bool transfer; // moves money between accounts: never income or expense
  final String? accountId; // income account, or the transfer's source
  final String? toAccountId; // transfers only
  const Tx(this.id, this.income, this.amount, this.title, this.category, this.method, this.date, this.raw,
      {this.transfer = false, this.accountId, this.toAccountId});

  String get key => '${transfer ? 't' : (income ? 'i' : 'e')}-$id';
}

enum ActivitySort { newest, oldest, largest }

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// Everything the Activity screen can filter and sort by. Pure data: see [applyFilter].
class ActivityFilter {
  final String query;
  final String type; // all | expense | income | transfer
  final Set<String> categories; // lower-case
  final Set<String> methods; // lower-case
  final Set<String> accounts; // account ids
  final DateTime? from, to; // inclusive, day precision
  final double? minAmount, maxAmount;
  final ActivitySort sort;

  const ActivityFilter({
    this.query = '',
    this.type = 'all',
    this.categories = const {},
    this.methods = const {},
    this.accounts = const {},
    this.from,
    this.to,
    this.minAmount,
    this.maxAmount,
    this.sort = ActivitySort.newest,
  });

  ActivityFilter copyWith({
    String? query,
    String? type,
    Set<String>? categories,
    Set<String>? methods,
    Set<String>? accounts,
    Object? from = _keep,
    Object? to = _keep,
    Object? minAmount = _keep,
    Object? maxAmount = _keep,
    ActivitySort? sort,
  }) =>
      ActivityFilter(
        query: query ?? this.query,
        type: type ?? this.type,
        categories: categories ?? this.categories,
        methods: methods ?? this.methods,
        accounts: accounts ?? this.accounts,
        from: identical(from, _keep) ? this.from : from as DateTime?,
        to: identical(to, _keep) ? this.to : to as DateTime?,
        minAmount: identical(minAmount, _keep) ? this.minAmount : minAmount as double?,
        maxAmount: identical(maxAmount, _keep) ? this.maxAmount : maxAmount as double?,
        sort: sort ?? this.sort,
      );

  static const _keep = Object();

  bool get hasDate => from != null || to != null;
  bool get hasAmount => minAmount != null || maxAmount != null;

  /// Filters that narrow the result (the search text and sort are not counted).
  int get activeCount =>
      (type != 'all' ? 1 : 0) + (categories.isNotEmpty ? 1 : 0) + (methods.isNotEmpty ? 1 : 0) + (accounts.isNotEmpty ? 1 : 0) + (hasDate ? 1 : 0) + (hasAmount ? 1 : 0);

  bool get isActive => activeCount > 0 || query.trim().isNotEmpty;

  /// Same sort, nothing else.
  ActivityFilter cleared() => ActivityFilter(sort: sort);
}

/// Filters then sorts [all]. Ties keep the incoming order.
List<Tx> applyFilter(List<Tx> all, ActivityFilter f) {
  final q = f.query.trim().toLowerCase();
  final from = f.from == null ? null : dayOf(f.from!);
  final to = f.to == null ? null : dayOf(f.to!);
  final out = all.where((t) {
    if (f.type == 'transfer' ? !t.transfer : (f.type != 'all' && (t.transfer || (f.type == 'income') != t.income))) return false;
    if (f.accounts.isNotEmpty && !f.accounts.contains(t.accountId) && !f.accounts.contains(t.toAccountId)) return false;
    if (f.categories.isNotEmpty && !f.categories.contains(t.category.toLowerCase())) return false;
    if (f.methods.isNotEmpty && !f.methods.contains((t.method ?? '').toLowerCase())) return false;
    final d = dayOf(t.date);
    if (from != null && d.isBefore(from)) return false;
    if (to != null && d.isAfter(to)) return false;
    if (f.minAmount != null && t.amount < f.minAmount!) return false;
    if (f.maxAmount != null && t.amount > f.maxAmount!) return false;
    if (q.isNotEmpty && !'${t.title} ${t.category} ${t.method ?? ''}'.toLowerCase().contains(q)) return false;
    return true;
  }).toList();
  switch (f.sort) {
    case ActivitySort.newest:
      out.sort((a, b) => b.date.compareTo(a.date));
    case ActivitySort.oldest:
      out.sort((a, b) => a.date.compareTo(b.date));
    case ActivitySort.largest:
      out.sort((a, b) => b.amount.compareTo(a.amount));
  }
  return out;
}

class ActivitySummary {
  final int count;
  final double income, expense;
  const ActivitySummary(this.count, this.income, this.expense);
  double get net => income - expense;
}

ActivitySummary summarize(Iterable<Tx> txs) {
  var n = 0;
  var inc = 0.0, exp = 0.0;
  for (final t in txs) {
    n++;
    if (t.transfer) continue; // transfers are never income or expense
    if (t.income) {
      inc += t.amount;
    } else {
      exp += t.amount;
    }
  }
  return ActivitySummary(n, inc, exp);
}

/// Date range presets used by the filter sheet.
(DateTime, DateTime) presetRange(String preset, DateTime now) {
  final today = dayOf(now);
  switch (preset) {
    case 'week':
      return (today.subtract(Duration(days: today.weekday - 1)), today);
    case 'last':
      return (DateTime(today.year, today.month - 1, 1), DateTime(today.year, today.month, 0));
    default:
      return (DateTime(today.year, today.month, 1), DateTime(today.year, today.month + 1, 0));
  }
}

String signedMoney(double v, String Function(num) fmt) => '${v >= 0 ? '+' : '−'}${fmt(v.abs())}';

/// Sticky strip: count, income, expense, net of what is currently shown.
class ActivitySummaryBar extends StatelessWidget {
  final ActivitySummary s;
  final String Function(num) fmt;
  const ActivitySummaryBar({super.key, required this.s, required this.fmt});

  @override
  Widget build(BuildContext context) {
    final inc = AppTheme.money(context, income: true), exp = AppTheme.money(context, income: false);
    Widget cell(String label, String value, [Color? color]) => Expanded(
          child: Column(children: [
            Text(label, style: Theme.of(context).textTheme.labelSmall),
            const SizedBox(height: 2),
            FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: AppTheme.amount(context, size: 14, color: color))),
          ]),
        );
    return Semantics(
      container: true,
      label: '${s.count} transactions, income ${fmt(s.income)}, expenses ${fmt(s.expense)}, net ${signedMoney(s.net, fmt)}',
      child: ExcludeSemantics(
        child: FlowCard(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          child: Row(children: [
            cell('Items', '${s.count}'),
            cell('Income', fmt(s.income), inc),
            cell('Expenses', fmt(s.expense), exp),
            cell('Net', signedMoney(s.net, fmt), s.net >= 0 ? inc : exp),
          ]),
        ),
      ),
    );
  }
}

/// Skeleton rows shown while the first load runs.
class ActivitySkeleton extends StatelessWidget {
  final int rows;
  const ActivitySkeleton({super.key, this.rows = 7});

  @override
  Widget build(BuildContext context) {
    final c = AppTheme.track(context);
    Widget bar(double w, double h) => Container(width: w, height: h, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(6)));
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        for (var i = 0; i < rows; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(children: [
              Container(width: 40, height: 40, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(12))),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(150, 12), const SizedBox(height: 7), bar(90, 10)])),
              bar(56, 12),
            ]),
          ),
      ],
    );
  }
}

/// Bottom sheet that edits an [ActivityFilter]. Returns the new filter, or null if dismissed.
Future<ActivityFilter?> showActivityFilterSheet(
  BuildContext context, {
  required ActivityFilter initial,
  required List<String> categories,
  required List<String> methods,
  List<(String, String)> accounts = const [], // (id, name)
}) =>
    showModalBottomSheet<ActivityFilter>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _FilterSheet(initial: initial, categories: categories, methods: methods, accounts: accounts),
    );

class _FilterSheet extends StatefulWidget {
  final ActivityFilter initial;
  final List<String> categories, methods;
  final List<(String, String)> accounts;
  const _FilterSheet({required this.initial, required this.categories, required this.methods, required this.accounts});

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late ActivityFilter f = widget.initial;
  late final _min = TextEditingController(text: _fmt(f.minAmount));
  late final _max = TextEditingController(text: _fmt(f.maxAmount));
  final _search = TextEditingController();

  static String _fmt(double? v) => v == null ? '' : (v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v');

  static double? _parse(String s) {
    final v = double.tryParse(s.trim().replaceAll(',', ''));
    return v != null && v.isFinite && v >= 0 ? v : null;
  }

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    _search.dispose();
    super.dispose();
  }

  bool get _rangeBad => f.minAmount != null && f.maxAmount != null && f.minAmount! > f.maxAmount!;

  bool _isPreset(String p) {
    if (f.from == null || f.to == null) return false;
    final r = presetRange(p, DateTime.now());
    return dayOf(f.from!) == r.$1 && dayOf(f.to!) == r.$2;
  }

  Future<void> _custom() async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: f.from != null && f.to != null ? DateTimeRange(start: f.from!, end: f.to!) : null,
    );
    if (r != null) setState(() => f = f.copyWith(from: dayOf(r.start), to: dayOf(r.end)));
  }

  void _toggle(Set<String> set, String v, {required bool category}) {
    final next = {...set};
    next.contains(v) ? next.remove(v) : next.add(v);
    setState(() => f = category ? f.copyWith(categories: next) : f.copyWith(methods: next));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _search.text.trim().toLowerCase();
    final cats = widget.categories.where((c) => q.isEmpty || c.toLowerCase().contains(q)).toList();
    final custom = f.hasDate && !_isPreset('week') && !_isPreset('month') && !_isPreset('last');
    Widget label(String s) => Padding(padding: const EdgeInsets.only(top: 18, bottom: 8), child: Text(s, style: theme.textTheme.titleSmall));

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            children: [
              Text('Filter activity', style: theme.textTheme.titleLarge),
              label('Type'),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'all', label: Text('All')),
                    ButtonSegment(value: 'expense', label: Text('Expense')),
                    ButtonSegment(value: 'income', label: Text('Income')),
                    ButtonSegment(value: 'transfer', label: Text('Transfer')),
                  ],
                  selected: {f.type},
                  onSelectionChanged: (s) => setState(() => f = f.copyWith(type: s.first)),
                ),
              ),
              label('Date'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                ChoiceChip(label: const Text('Any time'), selected: !f.hasDate, onSelected: (_) => setState(() => f = f.copyWith(from: null, to: null))),
                for (final p in const [('week', 'This week'), ('month', 'This month'), ('last', 'Last month')])
                  ChoiceChip(
                    label: Text(p.$2),
                    selected: _isPreset(p.$1),
                    onSelected: (_) {
                      final r = presetRange(p.$1, DateTime.now());
                      setState(() => f = f.copyWith(from: r.$1, to: r.$2));
                    },
                  ),
                ChoiceChip(
                  avatar: const Icon(Icons.date_range, size: 16),
                  label: Text(custom ? '${_short(f.from)} – ${_short(f.to)}' : 'Custom'),
                  selected: custom,
                  onSelected: (_) => _custom(),
                ),
              ]),
              label('Amount'),
              Row(children: [
                for (final c in [(_min, 'Min'), (_max, 'Max')]) ...[
                  Expanded(
                    child: TextField(inputFormatters: [LengthLimitingTextInputFormatter(12)],
                      controller: c.$1,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: c.$2, isDense: true),
                      onChanged: (v) => setState(() => f = c.$1 == _min ? f.copyWith(minAmount: _parse(v)) : f.copyWith(maxAmount: _parse(v))),
                    ),
                  ),
                  if (c.$1 == _min) const SizedBox(width: 12),
                ],
              ]),
              if (_rangeBad)
                const Padding(padding: EdgeInsets.only(top: 6), child: Text('Min is higher than max. Swap them to continue.', style: TextStyle(color: AppTheme.errorColor, fontSize: 12.5))),
              if (widget.accounts.isNotEmpty) ...[
                label('Account'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final a in widget.accounts)
                    FilterChip(
                      label: Text(a.$2, overflow: TextOverflow.ellipsis),
                      selected: f.accounts.contains(a.$1),
                      onSelected: (_) {
                        final next = {...f.accounts};
                        next.contains(a.$1) ? next.remove(a.$1) : next.add(a.$1);
                        setState(() => f = f.copyWith(accounts: next));
                      },
                    ),
                ]),
              ],
              if (widget.methods.isNotEmpty) ...[
                label('Payment method'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final m in widget.methods)
                    FilterChip(label: Text(capitalize(m)), selected: f.methods.contains(m.toLowerCase()), onSelected: (_) => _toggle(f.methods, m.toLowerCase(), category: false)),
                ]),
              ],
              label(f.categories.isEmpty ? 'Categories' : 'Categories (${f.categories.length})'),
              if (widget.categories.length > 6)
                TextField(inputFormatters: [LengthLimitingTextInputFormatter(100)],
                  controller: _search,
                  decoration: const InputDecoration(hintText: 'Search categories', prefixIcon: Icon(Icons.search), isDense: true),
                  onChanged: (_) => setState(() {}),
                ),
              const SizedBox(height: 4),
              if (cats.isEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text('No category matches "${_search.text.trim()}".', style: theme.textTheme.bodySmall))
              else
                SizedBox(
                  // Scales to 50+ categories: a fixed-height inner list, not 50 stacked rows.
                  height: (cats.length * 48.0).clamp(48.0, 240.0),
                  child: ListView.builder(
                    itemCount: cats.length,
                    itemExtent: 48,
                    itemBuilder: (_, i) {
                      final c = cats[i];
                      final on = f.categories.contains(c.toLowerCase());
                      final v = catVisual(c);
                      return CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: on,
                        onChanged: (_) => _toggle(f.categories, c.toLowerCase(), category: true),
                        secondary: IconTile(icon: v.icon, color: v.color, size: 32),
                        title: Text(capitalize(c), maxLines: 1, overflow: TextOverflow.ellipsis),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Row(children: [
              TextButton(
                onPressed: () => Navigator.pop(context, f.cleared().copyWith(query: f.query)),
                child: const Text('Reset all'),
              ),
              const SizedBox(width: 8),
              Expanded(child: FilledButton(onPressed: _rangeBad ? null : () => Navigator.pop(context, f), child: const Text('Show results'))),
            ]),
          ),
        ),
      ]),
    );
  }

  String _short(DateTime? d) => d == null ? '…' : '${d.day}/${d.month}';
}
