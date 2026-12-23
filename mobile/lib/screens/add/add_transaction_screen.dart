import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/repositories/catalog_repository.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/repositories/income_repository.dart';
import '../../core/repositories/transfer_repository.dart';
import '../../core/services/last_account.dart';
import '../../core/services/preferences_service.dart';
import '../../models/account_model.dart';
import '../../models/expense_model.dart';
import '../../models/income_model.dart';
import '../../widgets/account_widgets.dart';
import '../../widgets/category_picker.dart';
import '../../widgets/ui.dart';

/// One-screen add form for an expense or an income.
/// Continue = save and stay (amount and note cleared) so a run of entries is fast.
/// Save = save and close.
class AddTransactionScreen extends StatefulWidget {
  final bool income;

  /// Set one of these to edit an existing transaction instead of adding.
  final String? expenseId;
  final Map<String, dynamic>? incomeData;
  final Map<String, dynamic>? transferData;
  const AddTransactionScreen({super.key, this.income = false, this.expenseId, this.incomeData, this.transferData});

  @override
  State<AddTransactionScreen> createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends State<AddTransactionScreen> {
  // System defaults ship in the app (same names as the server's); user-created ones come from the local DB.
  static const _expenseCommon = ['food', 'transportation', 'utilities', 'entertainment', 'healthcare', 'personal', 'other'];
  static const _expenseDefaults = [..._expenseCommon, 'housing', 'insurance', 'education', 'savings', 'debt'];
  static const _incomeCommon = ['salary', 'freelance', 'business', 'gift', 'investment', 'other'];
  static const _incomeDefaults = _incomeCommon;
  static const _payDefaults = ['cash', 'card', 'bank transfer', 'mobile wallet'];

  late bool _income = widget.income || widget.incomeData != null;
  String? _editingId;
  DateTime? _createdAt;
  late bool _transfer = widget.transferData != null;
  bool get _editing => widget.expenseId != null || widget.incomeData != null || widget.transferData != null;
  // Accounts: Income gets an optional account; Transfer needs a From and a To.
  List<Account> _accounts = [];
  String? _accountId, _fromId, _toId, _lastUsedId;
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
  // Usage history, newest first: drives quick ordering and the "Recent" section.
  List<String> _expHist = [], _incHist = [], _expPayHist = [], _incPayHist = [];
  bool _touchedCat = false;
  final _lastCat = <bool, String?>{}; // category remembered per kind when toggling
  String? _snapshot; // edit mode: form state as loaded, to detect unsaved changes

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  List<String> get _cats => _income ? _incomeCats : _expenseCats;
  List<String> get _catHist => _income ? _incHist : _expHist;
  List<String> get _payHist => _income ? _incPayHist : _expPayHist;
  String _sig() => '$_amount|$_category|$_payment|$_date|${_note.text.trim()}|$_accountId|$_fromId|$_toId';
  bool get _dirty => _editing ? (_snapshot != null && _snapshot != _sig()) : (_amount != '0' || _note.text.trim().isNotEmpty);
  double get _value => double.tryParse(_amount) ?? 0;
  bool get _canSave => !_saving && (_transfer ? validateTransfer(fromId: _fromId, toId: _toId, amount: _value) == null : _value > 0 && _category != null);
  bool get _canTransfer => activeAccounts(_accounts).length >= 2 || (_editing && _transfer);

  @override
  void initState() {
    super.initState();
    _category = _cats.first;
    _payment = _methods.first;
    _loadCatalog().then((_) => _loadForEdit()).then((_) => _loadHistory());
    _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    final all = await context.read<AccountRepository>().getAccounts();
    final last = await lastUsedAccountId();
    if (!mounted) return;
    setState(() {
      _accounts = all;
      _lastUsedId = last;
      if (!_editing) {
        _accountId = defaultAccount(all, last)?.id;
        final d = transferDefaults(all, last);
        _fromId = d.$1;
        _toId = d.$2;
      }
    });
  }

  String _accName(String? id) => accountById(_accounts, id)?.name ?? (id == null ? 'Choose account' : 'Unknown account');

  /// [side]: 'from' | 'to' | null (the Income account chip).
  Future<void> _pickAccount(String? side) async {
    final prefs = context.read<PreferencesService>();
    final current = side == 'from' ? _fromId : (side == 'to' ? _toId : _accountId);
    final r = await showAccountPicker(
      context,
      accounts: _accounts,
      selectedId: current,
      title: side == 'from' ? 'From account' : (side == 'to' ? 'To account' : 'Account'),
      fmt: prefs.formatMoney,
      excludeId: side == 'from' ? _toId : (side == 'to' ? _fromId : null),
      allowNone: side == null,
    );
    if (r == null || !mounted) return;
    final created = r.account != null && accountById(_accounts, r.account!.id) == null;
    setState(() {
      if (created) _accounts = [..._accounts, r.account!];
      if (side == 'from') {
        _fromId = r.account?.id;
      } else if (side == 'to') {
        _toId = r.account?.id;
      } else {
        _accountId = r.account?.id;
      }
    });
  }

  Future<void> _addAccount() async {
    final a = await showAccountEditor(context, existing: _accounts);
    if (a == null || !mounted) return;
    await _loadAccounts();
    if (!mounted || !_transfer) return;
    final d = transferDefaults(_accounts, _lastUsedId);
    setState(() {
      _fromId = d.$1;
      _toId = d.$2;
    });
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  double _num(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

  Future<void> _loadForEdit() async {
    if (!_editing || !mounted) return;
    String? cat, pay, note;
    double amount = 0;
    DateTime date = _date;
    final inc = widget.incomeData;
    final tr = widget.transferData;
    if (tr != null) {
      _editingId = '${tr['id']}';
      amount = _num(tr['amount']);
      date = DateTime.tryParse('${tr['date']}') ?? date;
      note = '${tr['note'] ?? ''}';
      _fromId = '${tr['fromAccountId']}';
      _toId = '${tr['toAccountId']}';
    } else if (inc != null) {
      _accountId = inc['accountId'] as String?;
      _editingId = '${inc['id']}';
      amount = _num(inc['amount']);
      cat = '${inc['category']}';
      pay = inc['receivingMethod'] as String?;
      date = DateTime.tryParse('${inc['date']}') ?? date;
      note = '${inc['description'] ?? ''}';
    } else {
      final e = await context.read<ExpenseRepository>().getExpenseById(widget.expenseId!);
      if (!mounted) return;
      if (e == null) {
        Navigator.of(context).pop();
        return;
      }
      _editingId = e.id;
      _createdAt = e.createdAt;
      amount = e.amount;
      cat = e.categoryKey;
      pay = e.paymentMethod;
      date = DateTime(e.date.year, e.date.month, e.date.day);
      note = e.description;
      _accountId = e.accountId;
    }
    setState(() {
      _amount = amount == amount.roundToDouble() ? amount.toInt().toString() : amount.toStringAsFixed(2);
      if (cat != null && !_cats.contains(cat)) _cats.add(cat);
      _category = cat ?? _category;
      if (tr != null) _category = null; // not used by transfers
      if (pay != null && pay.isNotEmpty) {
        if (!_methods.contains(pay)) _methods.add(pay);
        _payment = pay;
      }
      _date = DateTime(date.year, date.month, date.day);
      _note.text = (note == null || note == capitalize(cat ?? '')) ? '' : note;
      _snapshot = _sig();
    });
  }

  Future<void> _loadHistory() async {
    List<String> expC = [], expP = [], incC = [], incP = [];
    final repo = context.read<ExpenseRepository>();
    final incomes = context.read<IncomeRepository>();
    try {
      final list = await repo.getExpenses();
      list.sort((a, b) => b.date.compareTo(a.date));
      final recent = list.take(300);
      expC = [for (final e in recent) e.categoryKey];
      expP = [for (final e in recent) if ((e.paymentMethod ?? '').isNotEmpty) e.paymentMethod!];
    } catch (_) {}
    try {
      final list = await incomes.getIncomes();
      list.sort((a, b) => b.date.compareTo(a.date));
      final recent = list.take(300);
      incC = [for (final i in recent) i.category];
      incP = [for (final i in recent) if ((i.receivingMethod ?? '').isNotEmpty) i.receivingMethod!];
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _expHist = expC;
      _incHist = incC;
      _expPayHist = expP;
      _incPayHist = incP;
      if (!_editing && !_touchedCat) {
        final q = quickItems(_cats, _catHist, null);
        if (q.isNotEmpty) _category = q.first;
      }
    });
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    final cats = context.read<CategoryRepository>();
    final pays = context.read<PaymentMethodRepository>();
    List<String> merge(List<String> defaults, Iterable<String> custom) {
      final seen = {for (final d in defaults) d.toLowerCase()};
      return [...defaults, for (final c in custom) if (c.trim().isNotEmpty && seen.add(c.trim().toLowerCase())) c.trim()];
    }

    List<String> ordered(List<String> all, List<String> common) => [
          ...common.where(all.contains),
          ...(all.where((c) => !common.contains(c)).toList()..sort()),
        ];
    var exp = _expenseDefaults.toList(), inc = _incomeDefaults.toList(), pay = _payDefaults.toList();
    try {
      exp = merge(_expenseDefaults, [for (final c in await cats.getCategories(type: 'expense')) c.name]);
      inc = merge(_incomeDefaults, [for (final c in await cats.getCategories(type: 'income')) c.name]);
      pay = merge(_payDefaults, [for (final m in await pays.getPaymentMethods()) m.name]);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _expenseCats = ordered(exp, _expenseCommon);
      _incomeCats = ordered(inc, _incomeCommon);
      _methods = pay;
      if (!_cats.contains(_category)) _category = _cats.first;
      if (!_methods.contains(_payment)) _payment = _methods.first;
    });
  }

  void _setMode(int m) {
    // 0 expense, 1 income, 2 transfer
    if (m == 2) {
      setState(() => _transfer = true);
      return;
    }
    if (_transfer) setState(() => _transfer = false);
    _setKind(m == 1);
  }

  void _setKind(bool income) {
    if (income == _income) return;
    setState(() {
      _lastCat[_income] = _category;
      _income = income;
      final back = _lastCat[income];
      _category = back != null && _cats.contains(back) ? back : quickItems(_cats, _catHist, null).first;
      _touchedCat = false;
    });
  }

  Future<String?> _create(String name, {required bool payment}) async {
    final String saved;
    try {
      saved = payment
          ? (await context.read<PaymentMethodRepository>().createPaymentMethod(name)).name
          : (await context.read<CategoryRepository>().createCategory(name, _income ? 'income' : 'expense')).name;
    } catch (_) {
      return 'Could not add it. Please try again.';
    }
    if (!mounted) return null;
    setState(() {
      final list = payment ? _methods : _cats;
      if (!list.contains(saved)) list.add(saved);
    });
    return null;
  }

  Future<void> _moreCategories() async {
    final kind = _income;
    final r = await showPickSheet(context,
        title: 'Choose a category',
        items: List.of(_cats),
        recent: recentItems(_cats, _catHist),
        selected: _category,
        noun: 'category',
        onCreate: (n) => _create(n, payment: false));
    if (r != null && mounted && kind == _income) {
      setState(() {
        _category = r;
        _touchedCat = true;
      });
    }
  }

  Future<void> _morePayments() async {
    final r = await showPickSheet(context,
        title: _income ? 'Received via' : 'Paid with',
        items: List.of(_methods),
        recent: recentItems(_methods, _payHist),
        selected: _payment,
        noun: 'payment method',
        icons: false,
        onCreate: (n) => _create(n, payment: true));
    if (r != null && mounted) setState(() => _payment = r);
  }

  Future<void> _close() async {
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Discard this entry?'),
          content: Text(_editing ? 'Your changes to this transaction will be lost.' : 'The amount you entered has not been saved.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard')),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    Navigator.of(context).pop(_added > 0);
  }

  void _press(String k) {
    HapticFeedback.selectionClick();
    setState(() => _amount = applyKey(_amount, k));
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isAfter(_today()) ? _today() : _date,
      firstDate: _date.isBefore(DateTime(2015)) ? _date : DateTime(2015),
      lastDate: _today(), // no future dates
    );
    if (picked != null) setState(() => _date = DateTime(picked.year, picked.month, picked.day));
  }

  /// Returns true when saved.
  Future<bool> _commit() async {
    if (!_canSave) return false;
    setState(() => _saving = true);
    final note = _note.text.trim();
    final name = _category ?? '';
    try {
      if (_transfer) {
        final repo = context.read<TransferRepository>();
        if (_editing) {
          final saved = await repo.updateTransfer(
              Transfer(id: _editingId!, fromAccountId: _fromId!, toAccountId: _toId!, amount: _value, date: _date, note: note));
          if (saved == null) throw Exception('not saved');
        } else {
          await repo.createTransfer(fromAccountId: _fromId!, toAccountId: _toId!, amount: _value, date: _date, note: note);
        }
        await setLastUsedAccountId(_fromId);
      } else if (_income) {
        final repo = context.read<IncomeRepository>();
        final now = DateTime.now();
        final built = Income(
          id: _editingId ?? '',
          amount: _value,
          description: note.isEmpty ? capitalize(name) : note,
          category: name,
          date: _date,
          receivingMethod: _payment,
          note: note.isEmpty ? null : note,
          accountId: _accountId,
          createdAt: now,
          updatedAt: now,
        );
        if (_editing) {
          if (await repo.updateIncome(built) == null) throw Exception('not saved');
        } else {
          await repo.createIncome(built);
        }
        await setLastUsedAccountId(_accountId);
      } else {
        final (cat, custom) = Expense.parseCategory(name);
        final repo = context.read<ExpenseRepository>();
        final built = Expense(
              id: _editingId ?? '',
              amount: _value,
              description: note.isEmpty ? capitalize(name) : note,
              category: cat,
              customCategory: custom,
              date: _date,
              paymentMethod: _payment,
              note: note.isEmpty ? null : note,
              accountId: _accountId,
              createdAt: _createdAt ?? DateTime.now(),
              updatedAt: DateTime.now(),
            );
        final saved = _editing ? await repo.updateExpense(built) : await repo.createExpense(built);
        if (saved == null) throw Exception('not saved');
      }
      return true;
    } catch (e) {
      if (mounted) {
        _toast('Could not save. Please try again.');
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

  Widget _transferAccounts(BuildContext context, PreferencesService prefs) {
    final theme = Theme.of(context);
    if (!_canTransfer) {
      final n = activeAccounts(_accounts).length;
      return FlowCard(
        key: const ValueKey('transfer_prompt'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(n == 0 ? 'Add two accounts to move money' : 'Add one more account to move money', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            n == 0 ? 'A transfer needs a From and a To account, for example Cash and Bank.' : 'You have one account. A transfer needs a second one to move money to.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _addAccount, child: const Text('Add account')),
        ]),
      );
    }
    final from = accountById(_accounts, _fromId);
    final warn = exceedsBalance(from, _value);
    Widget slot(String label, String? id, String side) => Expanded(
          child: Semantics(
            button: true,
            label: '$label account',
            child: InkWell(
              key: ValueKey('transfer_$side'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => _pickAccount(side),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.card(context),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: id == null ? AppTheme.rule(context) : AppTheme.indigo, width: id == null ? 1 : 1.5),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: theme.textTheme.labelSmall),
                  const SizedBox(height: 2),
                  Text(_accName(id), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                ]),
              ),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        slot('From', _fromId, 'from'),
        IconButton(
          key: const ValueKey('transfer_swap'),
          tooltip: 'Swap accounts',
          icon: const Icon(Icons.swap_horiz, color: AppTheme.indigo),
          onPressed: () => setState(() {
            final sw = swapAccounts(_fromId, _toId);
            _fromId = sw.$1;
            _toId = sw.$2;
          }),
        ),
        slot('To', _toId, 'to'),
      ]),
      if (warn)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '${prefs.formatMoney(_value)} is more than ${from!.name} holds (${prefs.formatMoney(from.balance)}). You can still save.',
            key: const ValueKey('transfer_warn'),
            style: const TextStyle(color: AppTheme.warningColor, fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final dark = AppTheme.isDark(context);
    final canSave = _canSave;
    final today = _today();
    final isToday = _date == today;
    final isYesterday = _date == today.subtract(const Duration(days: 1));

    final small = MediaQuery.sizeOf(context).height < 640;
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0; // keyboard up: hide keypad so nothing overflows
    final quickPay = quickItems(_methods, _payHist, _payment, max: 3);
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
      body: Column(children: [
        _clampScale(
          GradientHeader(
          padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 8, 16, 16),
          child: Column(children: [
            Row(children: [
              _GlassButton(icon: Icons.chevron_left, label: 'Close', onTap: _close),
              Expanded(
                child: Center(
                  child: _editing
                      ? Text(_transfer ? 'Edit transfer' : (_income ? 'Edit income' : 'Edit expense'), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700))
                      : Container(
                          width: 270,
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(color: Colors.white.withOpacity(0.16), borderRadius: BorderRadius.circular(14)),
                          child: Row(children: [
                            _Seg(label: 'Expense', on: !_transfer && !_income, onTap: () => _setMode(0)),
                            _Seg(label: 'Income', on: !_transfer && _income, onTap: () => _setMode(1)),
                            _Seg(label: 'Transfer', on: _transfer, onTap: () => _setMode(2)),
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
            Text(_transfer ? 'Transfer amount' : (_income ? 'Income amount' : 'Expense amount'), style: const TextStyle(color: Colors.white, fontSize: 13.5)),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${prefs.formatMoney(0).replaceAll(RegExp(r'[0-9.,]'), '')}$_amount',
                style: AppTheme.amount(context, size: 46, color: Colors.white),
              ),
            ),
          ]),
        )),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            children: [
              if (_transfer) ...[
                _transferAccounts(context, prefs),
                const SizedBox(height: 16),
              ] else ...[
              Text('Category', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              CategoryGrid(
                quick: quickItems(_cats, _catHist, _category),
                selected: _category,
                onSelect: (c) => setState(() {
                  _category = c;
                  _touchedCat = true;
                }),
                onMore: _moreCategories,
              ),
              const SizedBox(height: 16),
              ],
              Text('Date', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                _Chip(label: 'Today', on: isToday, onTap: () => setState(() => _date = today)),
                _Chip(label: 'Yesterday', on: isYesterday, onTap: () => setState(() => _date = today.subtract(const Duration(days: 1)))),
                _Chip(label: (isToday || isYesterday) ? 'Pick date' : _dateLabel(), on: !(isToday || isYesterday), icon: Icons.calendar_today_outlined, onTap: _pickDate),
              ]),
              if (!_transfer) ...[
              const SizedBox(height: 16),
              Text(_income ? 'Received via' : 'Paid with', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in quickPay) _Chip(label: capitalize(m), on: m == _payment, onTap: () => setState(() => _payment = m)),
                _Chip(label: _methods.length > 3 ? 'More' : 'Add new', on: false, icon: _methods.length > 3 ? Icons.more_horiz : Icons.add, onTap: _morePayments),
              ]),
              ...[

                const SizedBox(height: 16),
                Text('Account', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                Wrap(children: [
                  _Chip(
                    key: const ValueKey('account_chip'),
                    label: _accountId == null ? 'No account' : _accName(_accountId),
                    on: _accountId != null,
                    icon: Icons.account_balance_wallet_outlined,
                    onTap: () => _pickAccount(null),
                  ),
                ]),
              ],
              ],
              const SizedBox(height: 16),
              Text('Note', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              TextField(
                controller: _note,
                maxLength: 200,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: _transfer ? 'e.g. Cash to bank' : (_income ? 'e.g. December salary' : 'e.g. Lunch with team'),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        _clampScale(Container(
          padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + MediaQuery.of(context).padding.bottom),
          decoration: BoxDecoration(
            color: AppTheme.card(context),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: dark ? null : const [BoxShadow(color: Color(0x1414162B), blurRadius: 14, offset: Offset(0, -3))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (!typing) ...[
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                childAspectRatio: small ? 4.2 : 2.9,
                children: [
                  for (final k in ['1', '2', '3', '4', '5', '6', '7', '8', '9', '.', '0', 'b'])
                    _Key(label: k, onTap: () => _press(k)),
                ],
              ),
              const SizedBox(height: 10),
            ],
            Row(children: [
              if (!_editing) ...[
                Expanded(child: OutlinedButton(onPressed: canSave ? _continue : null, child: const Text('Continue'))),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: ElevatedButton(
                  onPressed: canSave ? _save : null,
                  child: _saving
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                      : Text(_editing ? 'Save changes' : 'Save'),
                ),
              ),
            ]),
            if (!_editing && !typing && !small) ...[
              const SizedBox(height: 6),
              Text('Continue saves this one and keeps the form open for the next.', style: Theme.of(context).textTheme.labelSmall, textAlign: TextAlign.center),
            ],
          ]),
        )),
      ]),
      ),
    );
  }
}

/// Keypad rule: digits append (max 9 integer digits, 2 decimals), '.' once ('.' first gives 0.), 'b' deletes, a lone 0 is replaced.
String applyKey(String a, String k) {
  if (k == 'b') return a.length > 1 ? a.substring(0, a.length - 1) : '0';
  if (k == '.') return a.contains('.') ? a : '$a.';
  if (a == '0') return k;
  if (!a.contains('.') && a.length >= 9) return a;
  if (a.contains('.') && a.split('.')[1].length >= 2) return a;
  return a + k;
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

class _Chip extends StatelessWidget {
  final String label;
  final bool on;
  final IconData? icon;
  final VoidCallback onTap;
  const _Chip({super.key, required this.label, required this.on, required this.onTap, this.icon});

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

/// Fixed (non-scrolling) chrome must not outgrow small screens at large font sizes.
Widget _clampScale(Widget child) => Builder(
      builder: (c) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: MediaQuery.textScalerOf(c).clamp(maxScaleFactor: 1.15)),
        child: child,
      ),
    );
