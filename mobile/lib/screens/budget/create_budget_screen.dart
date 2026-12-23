import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/budget_repository.dart';
import '../../core/repositories/catalog_repository.dart';
import '../../core/services/preferences_service.dart';
import '../../models/budget_model.dart';
import '../../models/expense_model.dart';
import '../../widgets/budget_widgets.dart';
import '../../widgets/ui.dart';

const maxBudget = 1000000000.0; // the server rejects anything above this

/// Parses what the user typed ("1,200.50" is not supported on purpose: no grouping while typing).
double? parseBudgetAmount(String raw) => double.tryParse(raw.trim().replaceAll(',', '.'));

/// Null when [raw] is a usable budget amount, else what to fix.
String? validateBudgetAmount(String raw) {
  if (raw.trim().isEmpty) return 'Enter how much you want to spend.';
  final v = parseBudgetAmount(raw);
  if (v == null || v.isNaN || v.isInfinite) return 'Enter a valid amount.';
  if (v <= 0) return 'The limit must be more than 0.';
  if (v > maxBudget) return 'That is too large. The most you can set is 1,000,000,000.';
  return null;
}

/// Create or edit one budget. Pops with `true` when something was saved.
/// Arguments (all optional): budgetId, category (ExpenseCategory or name), month, year.
class CreateBudgetScreen extends StatefulWidget {
  final String? budgetId;
  const CreateBudgetScreen({super.key, this.budgetId});

  @override
  State<CreateBudgetScreen> createState() => _CreateBudgetScreenState();
}

class _CreateBudgetScreenState extends State<CreateBudgetScreen> {
  static final _defaults = [for (final c in ExpenseCategory.values) c.name];

  final _amount = TextEditingController();
  List<String> _cats = _defaults;
  String? _category;
  late int _month = DateTime.now().month;
  late int _year = DateTime.now().year;
  double _threshold = BudgetStat.defaultThreshold.toDouble();

  Budget? _existing; // the budget being edited, if any
  bool _loading = true;
  bool _saving = false;
  bool _started = false;
  String? _error;
  String? _amountError;

  // What the form looked like when it opened, to know if there is anything to lose.
  String _initialAmount = '';
  String? _initialCategory;
  int _initialMonth = 0, _initialYear = 0;
  double _initialThreshold = BudgetStat.defaultThreshold.toDouble();

  bool get _editing => _existing != null;
  bool get _dirty =>
      _amount.text != _initialAmount ||
      _category != _initialCategory ||
      _month != _initialMonth ||
      _year != _initialYear ||
      _threshold != _initialThreshold;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _init();
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  Future<void> _init() async {
    final args = ModalRoute.of(context)?.settings.arguments;
    final map = args is Map ? args : const {};
    final repo = context.read<BudgetRepository>();
    final catalog = context.read<CategoryRepository>();

    final c = map['category'];
    if (c is ExpenseCategory) _category = c.name;
    if (c is String && c.isNotEmpty) _category = c;
    _month = (map['month'] as int?) ?? _month;
    _year = (map['year'] as int?) ?? _year;

    try {
      final id = widget.budgetId ?? map['budgetId'] as String?;
      if (id != null) {
        final b = await repo.getBudgetById(id);
        if (b != null) await _loadExisting(b);
      }
      try {
        final names = (await catalog.getCategories(type: 'expense')).map((c) => c.name.trim()).where((n) => n.isNotEmpty).toList();
        if (names.isNotEmpty) _cats = {...names, ..._defaults}.toList()..sort();
      } catch (_) {} // the built-in categories still work
      if (_category != null && !_cats.contains(_category)) _cats = [..._cats, _category!];
    } catch (_) {
      _error = 'Could not load this budget. Go back and try again.';
    }
    if (!mounted) return;
    _snapshot();
    setState(() => _loading = false);
  }

  Future<void> _loadExisting(Budget b) async {
    _existing = b;
    _category = b.categoryKey;
    _month = b.month;
    _year = b.year;
    _amount.text = _fmt(b.amount);
    _threshold = (await BudgetAlerts.get(b.id)).toDouble();
  }

  void _snapshot() {
    _initialAmount = _amount.text;
    _initialCategory = _category;
    _initialMonth = _month;
    _initialYear = _year;
    _initialThreshold = _threshold;
  }

  Future<void> _pickCategory() async {
    final c = await pickCategory(context, options: _cats, selected: _category);
    if (c != null) setState(() => _category = c);
  }

  void _shiftMonth(int d) {
    final m = DateTime(_year, _month + d);
    setState(() {
      _month = m.month;
      _year = m.year;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final problem = validateBudgetAmount(_amount.text);
    setState(() {
      _amountError = problem;
      _error = null;
    });
    if (problem != null) return;
    if (_category == null) {
      setState(() => _error = 'Choose a category for this budget.');
      return;
    }
    setState(() => _saving = true);
    try {
      final repo = context.read<BudgetRepository>();
      final amount = double.parse(parseBudgetAmount(_amount.text)!.toStringAsFixed(2));

      // One budget per category per month.
      final same = (await repo.getBudgets(month: _month, year: _year)).where((b) => b.categoryKey == _category && b.id != _existing?.id);
      if (same.isNotEmpty) {
        if (!mounted) return;
        setState(() => _saving = false);
        final edit = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Budget already exists'),
            content: Text('You already have a ${capitalize(_category!)} budget for ${DateFormat('MMMM yyyy').format(DateTime(_year, _month))}. Edit that one instead?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Edit existing')),
            ],
          ),
        );
        if (edit == true && mounted) {
          await _loadExisting(same.first);
          _snapshot();
          setState(() {});
        }
        return;
      }

      final (cat, custom) = Expense.parseCategory(_category);
      final now = DateTime.now();
      final saved = _editing
          ? await repo.updateBudget(_existing!.copyWith(amount: amount, category: cat, customCategory: custom, clearCustomCategory: custom == null, month: _month, year: _year))
          : await repo.createBudget(Budget(id: '', amount: amount, category: cat, customCategory: custom, month: _month, year: _year, createdAt: now, updatedAt: now));
      if (saved == null) throw Exception('not saved');
      await BudgetAlerts.set(saved.id, _threshold.round());
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save this budget. Try again.';
      });
    }
  }

  Future<void> _confirmDiscard() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your changes to this budget have not been saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Discard')),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final theme = Theme.of(context);
    final sub = AppTheme.sub(context);
    final amount = parseBudgetAmount(_amount.text);
    final days = DateTime(_year, _month + 1, 0).day;
    final v = catVisual(_category);

    return PopScope(
      canPop: !_dirty || _saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        body: Column(children: [
          GradientHeader(
            padding: EdgeInsets.fromLTRB(8, MediaQuery.of(context).padding.top + 4, 20, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () => Navigator.maybePop(context),
                ),
                Expanded(
                  child: Text(_editing ? 'Edit budget' : 'New budget',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Monthly limit (${prefs.currency})', style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
                  TextField(
                    controller: _amount,
                    enabled: !_loading,
                    autofocus: false,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textInputAction: TextInputAction.done,
                    inputFormatters: [
                      TextInputFormatter.withFunction((o, n) => n.copyWith(text: n.text.replaceAll(',', '.'))),
                      FilteringTextInputFormatter.allow(RegExp(r'^\d{0,10}\.?\d{0,2}')),
                    ],
                    onChanged: (_) => setState(() => _amountError = null),
                    cursorColor: Colors.white,
                    style: AppTheme.amount(context, size: 40, color: Colors.white, weight: FontWeight.w800),
                    decoration: const InputDecoration(
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: 6),
                      hintText: '0',
                      hintStyle: TextStyle(color: Colors.white54),
                    ),
                  ),
                  if (_amountError != null)
                    Text(_amountError!, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                ]),
              ),
            ]),
          ),
          Expanded(
            child: _loading
                ? const Padding(padding: EdgeInsets.all(20), child: Column(children: [SkeletonBlock(height: 72), SizedBox(height: 12), SkeletonBlock(height: 72)]))
                : SingleChildScrollView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.all(20),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (_error != null)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 16),
                          decoration: BoxDecoration(color: AppTheme.errorColor.withOpacity(0.12), borderRadius: BorderRadius.circular(14)),
                          child: Text(_error!, style: TextStyle(color: AppTheme.money(context, income: false), fontWeight: FontWeight.w600)),
                        ),
                      Text('Category', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 8),
                      FlowCard(
                        onTap: _pickCategory,
                        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                        child: Row(children: [
                          IconTile(icon: v.icon, color: v.color),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(_category == null ? 'Choose a category' : capitalize(_category!),
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                          ),
                          const Icon(Icons.unfold_more),
                        ]),
                      ),
                      const SizedBox(height: 20),
                      Text('Month', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 8),
                      FlowCard(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                        child: Row(children: [
                          IconButton(tooltip: 'Previous month', icon: const Icon(Icons.chevron_left), onPressed: () => _shiftMonth(-1)),
                          Expanded(
                            child: Text(DateFormat('MMMM yyyy').format(DateTime(_year, _month)),
                                textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
                          ),
                          IconButton(tooltip: 'Next month', icon: const Icon(Icons.chevron_right), onPressed: () => _shiftMonth(1)),
                        ]),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        amount != null && amount > 0 && amount <= maxBudget
                            ? 'Starts on the 1st and resets every month. That is about ${prefs.formatMoney(amount / days)} a day.'
                            : 'Starts on the 1st. Weekly and yearly budgets are not available yet.',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 20),
                      Row(children: [
                        Expanded(child: Text('Warn me at', style: theme.textTheme.titleSmall)),
                        Text('${_threshold.round()}%', style: theme.textTheme.titleMedium),
                      ]),
                      Slider(
                        min: 50,
                        max: 100,
                        divisions: 10,
                        value: _threshold,
                        label: '${_threshold.round()}%',
                        onChanged: (x) => setState(() => _threshold = x),
                      ),
                      Text(
                        'The budget turns amber once you have used ${_threshold.round()}% of it, and red when you go over.',
                        style: TextStyle(color: sub, fontSize: 12.5),
                      ),
                    ]),
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _loading || _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                      : Text(_editing ? 'Save changes' : 'Create budget'),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
