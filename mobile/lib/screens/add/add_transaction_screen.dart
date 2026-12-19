import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../models/expense_model.dart';
import '../../widgets/ui.dart';

/// One-screen add form for an expense or an income.
/// Continue = save and stay (amount and note cleared) so a run of entries is fast.
/// Save = save and close.
class AddTransactionScreen extends StatefulWidget {
  final bool income;
  const AddTransactionScreen({super.key, this.income = false});

  @override
  State<AddTransactionScreen> createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends State<AddTransactionScreen> {
  static const _expenseDefaults = ['food', 'transportation', 'utilities', 'entertainment', 'healthcare', 'personal', 'other'];
  static const _incomeDefaults = ['salary', 'freelance', 'business', 'gift', 'interest', 'other'];
  static const _payDefaults = ['cash', 'card', 'bank transfer', 'mobile wallet'];

  late bool _income = widget.income;
  String _amount = '0';
  String? _category;
  String? _payment;
  DateTime _date = _today();
  final _note = TextEditingController();
  List<String> _expenseCats = List.of(_expenseDefaults);
  List<String> _incomeCats = List.of(_incomeDefaults);
  List<String> _methods = List.of(_payDefaults);
  bool _saving = false;
  int _added = 0;

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  List<String> get _cats => _income ? _incomeCats : _expenseCats;
  double get _value => double.tryParse(_amount) ?? 0;
  bool get _canSave => _value > 0 && _category != null && !_saving;

  @override
  void initState() {
    super.initState();
    _category = _cats.first;
    _payment = _methods.first;
    _loadCatalog();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    final api = context.read<FinanceApi>();
    Future<List<String>> names(Future<List<Map<String, dynamic>>> f, List<String> fallback) async {
      try {
        final list = (await f).map((c) => '${c['name'] ?? ''}'.trim()).where((n) => n.isNotEmpty).toList();
        return list.isEmpty ? fallback : list;
      } catch (_) {
        return fallback;
      }
    }

    List<String> ordered(List<String> all, List<String> common) => [
          ...common.where(all.contains),
          ...(all.where((c) => !common.contains(c)).toList()..sort()),
        ];
    final exp = ordered(await names(api.categories(type: 'expense'), _expenseDefaults), _expenseDefaults);
    final inc = ordered(await names(api.categories(type: 'income'), _incomeDefaults), _incomeDefaults);
    final pay = await names(api.paymentMethods(), _payDefaults);
    if (!mounted) return;
    setState(() {
      _expenseCats = exp;
      _incomeCats = inc;
      _methods = pay;
      if (!_cats.contains(_category)) _category = _cats.first;
      if (!_methods.contains(_payment)) _payment = _methods.first;
    });
  }

  void _setKind(bool income) {
    if (income == _income) return;
    setState(() {
      _income = income;
      _category = _cats.first;
    });
  }

  void _press(String k) {
    HapticFeedback.selectionClick();
    var a = _amount;
    if (k == 'b') {
      a = a.length > 1 ? a.substring(0, a.length - 1) : '0';
    } else if (k == '.') {
      if (!a.contains('.')) a += '.';
    } else if (a == '0') {
      a = k;
    } else if (a.replaceAll('.', '').length < 9 && !(a.contains('.') && a.split('.')[1].length >= 2)) {
      a += k;
    }
    setState(() => _amount = a);
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked != null) setState(() => _date = DateTime(picked.year, picked.month, picked.day));
  }

  /// Returns true when saved.
  Future<bool> _commit() async {
    if (!_canSave) return false;
    setState(() => _saving = true);
    final note = _note.text.trim();
    final name = _category!;
    try {
      if (_income) {
        await context.read<FinanceApi>().createIncome(
              amount: _value,
              description: note.isEmpty ? capitalize(name) : note,
              category: name,
              date: _date,
              receivingMethod: _payment,
              note: note.isEmpty ? null : note,
            );
      } else {
        final (cat, custom) = Expense.parseCategory(name);
        final saved = await context.read<ExpenseRepository>().createExpense(Expense(
              id: '',
              amount: _value,
              description: note.isEmpty ? capitalize(name) : note,
              category: cat,
              customCategory: custom,
              date: _date,
              paymentMethod: _payment,
              note: note.isEmpty ? null : note,
              createdAt: DateTime.now(),
              updatedAt: DateTime.now(),
            ));
        if (saved == null) throw Exception('not saved');
      }
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not save. Check your connection and try again.')));
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _continue() async {
    final prefs = context.read<PreferencesService>();
    final amountText = prefs.formatMoney(_value);
    if (await _commit() && mounted) {
      HapticFeedback.lightImpact();
      setState(() {
        _amount = '0';
        _note.clear();
        _added++;
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(duration: const Duration(milliseconds: 1400), content: Text('Saved $amountText. Add the next one.')));
    }
  }

  Future<void> _save() async {
    if (await _commit() && mounted) Navigator.of(context).pop(true);
  }

  String _dateLabel() {
    final t = _today();
    if (_date == t) return 'Today';
    if (_date == t.subtract(const Duration(days: 1))) return 'Yesterday';
    return context.read<PreferencesService>().formatDate(_date);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final dark = AppTheme.isDark(context);
    final canSave = _canSave;
    final today = _today();
    final isToday = _date == today;
    final isYesterday = _date == today.subtract(const Duration(days: 1));

    return Scaffold(
      body: Column(children: [
        GradientHeader(
          padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 8, 16, 16),
          child: Column(children: [
            Row(children: [
              _GlassButton(icon: Icons.chevron_left, label: 'Close', onTap: () => Navigator.of(context).pop(_added > 0)),
              Expanded(
                child: Center(
                  child: Container(
                    width: 210,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(color: Colors.white.withOpacity(0.16), borderRadius: BorderRadius.circular(14)),
                    child: Row(children: [
                      _Seg(label: 'Expense', on: !_income, onTap: () => _setKind(false)),
                      _Seg(label: 'Income', on: _income, onTap: () => _setKind(true)),
                    ]),
                  ),
                ),
              ),
              SizedBox(
                width: 64,
                child: _added > 0
                    ? Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                        decoration: BoxDecoration(color: Colors.white.withOpacity(0.2), borderRadius: BorderRadius.circular(12)),
                        child: Text('$_added added', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                      )
                    : null,
              ),
            ]),
            const SizedBox(height: 12),
            Text(_income ? 'Income amount' : 'Expense amount', style: const TextStyle(color: Colors.white, fontSize: 13.5)),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${prefs.formatMoney(0).replaceAll(RegExp(r'[0-9.,]'), '')}$_amount',
                style: AppTheme.amount(context, size: 46, color: Colors.white),
              ),
            ),
          ]),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            children: [
              Text('Category', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 1.5,
                children: [
                  for (final c in _cats)
                    _CatChip(name: c, selected: c == _category, onTap: () => setState(() => _category = c)),
                ],
              ),
              const SizedBox(height: 16),
              Text('Date', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                _Chip(label: 'Today', on: isToday, onTap: () => setState(() => _date = today)),
                _Chip(label: 'Yesterday', on: isYesterday, onTap: () => setState(() => _date = today.subtract(const Duration(days: 1)))),
                _Chip(label: (isToday || isYesterday) ? 'Pick date' : _dateLabel(), on: !(isToday || isYesterday), icon: Icons.calendar_today_outlined, onTap: _pickDate),
              ]),
              const SizedBox(height: 16),
              Text(_income ? 'Received via' : 'Paid with', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in _methods) _Chip(label: capitalize(m), on: m == _payment, onTap: () => setState(() => _payment = m)),
              ]),
              const SizedBox(height: 16),
              Text('Note', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              TextField(
                controller: _note,
                maxLength: 100,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: _income ? 'e.g. December salary' : 'e.g. Lunch with team',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + MediaQuery.of(context).padding.bottom),
          decoration: BoxDecoration(
            color: AppTheme.card(context),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: dark ? null : const [BoxShadow(color: Color(0x1414162B), blurRadius: 14, offset: Offset(0, -3))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              childAspectRatio: 2.9,
              children: [
                for (final k in ['1', '2', '3', '4', '5', '6', '7', '8', '9', '.', '0', 'b'])
                  _Key(label: k, onTap: () => _press(k)),
              ],
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: canSave ? _continue : null, child: const Text('Continue'))),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  onPressed: canSave ? _save : null,
                  child: _saving
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                      : const Text('Save'),
                ),
              ),
            ]),
            const SizedBox(height: 6),
            Text('Continue saves this one and keeps the form open for the next.', style: Theme.of(context).textTheme.labelSmall, textAlign: TextAlign.center),
          ]),
        ),
      ]),
    );
  }
}

class _GlassButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _GlassButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: Colors.white.withOpacity(0.18), shape: BoxShape.circle),
            child: Icon(icon, color: Colors.white, size: 26),
          ),
        ),
      );
}

class _Seg extends StatelessWidget {
  final String label;
  final bool on;
  final VoidCallback onTap;
  const _Seg({required this.label, required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) => Expanded(
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(color: on ? Colors.white : Colors.transparent, borderRadius: BorderRadius.circular(11)),
            child: Text(label, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: on ? AppTheme.indigo : Colors.white)),
          ),
        ),
      );
}

class _CatChip extends StatelessWidget {
  final String name;
  final bool selected;
  final VoidCallback onTap;
  const _CatChip({required this.name, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final v = catVisual(name);
    final dark = AppTheme.isDark(context);
    return Semantics(
      button: true,
      selected: selected,
      label: capitalize(name),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: selected ? AppTheme.indigo.withOpacity(dark ? 0.25 : 0.1) : AppTheme.card(context),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? AppTheme.indigo : AppTheme.rule(context), width: selected ? 1.8 : 1),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconTile(icon: v.icon, color: v.color, size: 36),
            const SizedBox(height: 5),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(capitalize(name), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool on;
  final IconData? icon;
  final VoidCallback onTap;
  const _Chip({required this.label, required this.on, required this.onTap, this.icon});

  @override
  Widget build(BuildContext context) {
    final dark = AppTheme.isDark(context);
    return Semantics(
      button: true,
      selected: on,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13), // 44px tall, as wide as its label
          decoration: BoxDecoration(
            color: on ? AppTheme.indigo.withOpacity(dark ? 0.25 : 0.1) : AppTheme.card(context),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: on ? AppTheme.indigo : AppTheme.rule(context), width: on ? 1.8 : 1),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 16), const SizedBox(width: 6)],
            Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

class _Key extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _Key({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final back = label == 'b';
    return Semantics(
      button: true,
      label: back ? 'Delete' : (label == '.' ? 'Decimal point' : label),
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(color: Theme.of(context).scaffoldBackgroundColor, borderRadius: BorderRadius.circular(12)),
          child: back
              ? const Icon(Icons.backspace_outlined, size: 22)
              : Text(label, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }
}
