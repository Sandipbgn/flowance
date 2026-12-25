import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../profile/activity_log_screen.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/local/local_attachment_repository.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/repositories/catalog_repository.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/repositories/income_repository.dart';
import '../../core/repositories/transfer_repository.dart';
import '../../core/services/last_account.dart';
import '../../core/services/preferences_service.dart';
import '../../core/voice/voice_service.dart';
import '../voice/voice_entry.dart';
import '../../models/account_model.dart';
import '../../models/catalog_models.dart';
import '../../models/expense_model.dart';
import '../../models/income_model.dart';
import '../../widgets/account_widgets.dart';
import '../../widgets/attachment_strip.dart';
import '../../widgets/category_picker.dart';
import '../../widgets/date_sheet.dart';
import '../../widgets/responsive_frame.dart';
import '../../widgets/ui.dart';
import 'add_form_logic.dart';

/// Review-screen hand-off: what the add form edits for one voice draft, and what it returns on Done (ids, not names, for accounts).
class DraftPrefill {
  final bool income, transfer;
  final double amount;
  final String? category, accountId, fromId, toId; // accountId: Expense/Income account; fromId/toId: Transfer
  final DateTime date;
  final String note;
  const DraftPrefill({this.income = false, this.transfer = false, required this.amount, this.category, this.accountId, this.fromId, this.toId, required this.date, this.note = ''});
}

/// One-screen add form for an expense or an income.
/// Continue = save and stay (amount and note cleared; date, category and account stay) so a run of entries is fast.
/// Save = save and close.
class AddTransactionScreen extends StatefulWidget {
  final bool income;

  /// Set one of these to edit an existing transaction instead of adding.
  final String? expenseId;
  final Map<String, dynamic>? incomeData;
  final Map<String, dynamic>? transferData;

  /// Opens a new entry on the Transfer side (Wallet tab shortcut).
  final bool startAsTransfer;

  /// Voice review: edit one drafted transaction. Nothing is saved; Done pops the edited [DraftPrefill] (Close pops null).
  final DraftPrefill? prefill;
  const AddTransactionScreen({super.key, this.income = false, this.expenseId, this.incomeData, this.transferData, this.startAsTransfer = false, this.prefill});

  @override
  State<AddTransactionScreen> createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends State<AddTransactionScreen> {
  late bool _income = widget.income || widget.incomeData != null || (widget.prefill?.income ?? false);
  String? _editingId;
  DateTime? _createdAt;
  late bool _transfer = widget.transferData != null || widget.startAsTransfer || (widget.prefill?.transfer ?? false);
  bool get _drafting => widget.prefill != null;
  bool get _editing => widget.expenseId != null || widget.incomeData != null || widget.transferData != null;
  // One account selector (expense: Account, income: Received in); Transfer needs a From and a To.
  List<Account> _accounts = [];
  String? _accountId, _fromId, _toId, _lastUsedId;
  String? _legacyMethod; // old row with a payment method but no account: shown as a read-only chip until the user picks one
  final _amountCtl = TextEditingController();
  final _amountFocus = FocusNode();
  String? _category;
  DateTime _date = _today();
  final _note = TextEditingController();
  late var _att = AttachmentController(repository: context.read<LocalAttachmentRepository>());
  List<String> _expenseCats = List.of(kDefaultExpenseCategories);
  List<String> _incomeCats = List.of(kDefaultIncomeCategories);
  bool _saving = false;
  int _added = 0;
  // Usage history, newest first: the "Recent" section of the category sheet and the most used account chips.
  List<String> _expHist = [], _incHist = [], _expAccHist = [], _incAccHist = [];
  final _lastCat = <bool, String?>{}; // category remembered per kind when toggling
  String? _snapshot; // edit mode: form state as loaded, to detect unsaved changes

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  String get _amount => amountState(_amountCtl.text);
  List<String> get _cats => _income ? _incomeCats : _expenseCats;
  List<String> get _catHist => _income ? _incHist : _expHist;
  List<String> get _accHist => _income ? _incAccHist : _expAccHist;
  String _sig() => '$_income|$_transfer|$_amount|$_category|$_legacyMethod|$_date|${_note.text.trim()}|$_accountId|$_fromId|$_toId';
  bool get _dirty => _att.dirty || ((_editing || _drafting) ? (_snapshot != null && _snapshot != _sig()) : (_amount != '0' || _note.text.trim().isNotEmpty));
  double get _value => double.tryParse(_amount) ?? 0;
  bool get _canSave => !_saving && (_transfer ? validateTransfer(fromId: _fromId, toId: _toId, amount: _value) == null : _value > 0 && _category != null);
  bool get _canTransfer => activeAccounts(_accounts).length >= 2 || (_editing && _transfer);

  @override
  void initState() {
    super.initState();
    _category = _cats.first;
    _init();
    context.read<VoiceService?>()?.refresh(); // mic visibility: cached for minutes, never blocks the form
  }

  Future<void> _init() async {
    await _loadAccounts();
    await _loadCatalog();
    await _loadForEdit();
    _applyPrefill();
    await _loadHistory();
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

  /// [side]: 'from' | 'to' | null (the Expense/Income account selector).
  Future<void> _pickAccount(String? side) async {
    final prefs = context.read<PreferencesService>();
    final current = side == 'from' ? _fromId : (side == 'to' ? _toId : _accountId);
    final r = await showAccountPicker(
      context,
      accounts: _accounts,
      selectedId: current,
      title: side == 'from' ? 'From account' : (side == 'to' ? 'To account' : (_income ? 'Received in' : 'Account')),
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
        _legacyMethod = null;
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
      _att.load('income', _editingId!);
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
      _att.load('expense', e.id);
      _createdAt = e.createdAt;
      amount = e.amount;
      cat = e.categoryKey;
      pay = e.paymentMethod;
      date = DateTime(e.date.year, e.date.month, e.date.day);
      note = e.description;
      _accountId = e.accountId;
    }
    setState(() {
      _amountCtl.text = amount <= 0 ? '' : (amount == amount.roundToDouble() ? amount.toInt().toString() : amount.toStringAsFixed(2));
      if (cat != null && !_cats.contains(cat)) _cats.add(cat);
      _category = cat ?? _category;
      if (tr != null) _category = null; // not used by transfers
      // An old row has a method but no account: keep showing (and saving) the method until the user picks an account.
      if (_accountId == null && pay != null && pay.trim().isNotEmpty) _legacyMethod = pay.trim();
      _date = DateTime(date.year, date.month, date.day);
      _note.text = (note == null || note == capitalize(cat ?? '')) ? '' : note;
      _snapshot = _sig();
    });
  }

  void _applyPrefill() {
    final p = widget.prefill;
    if (p == null || !mounted) return;
    setState(() {
      _amountCtl.text = p.amount <= 0 ? '' : (p.amount == p.amount.roundToDouble() ? p.amount.toInt().toString() : p.amount.toStringAsFixed(2));
      final c = p.category;
      if (c != null && !_cats.contains(c)) _cats.add(c);
      _category = c;
      _date = DateTime(p.date.year, p.date.month, p.date.day);
      _note.text = p.note;
      if (p.transfer) {
        _fromId = p.fromId;
        _toId = p.toId;
      } else {
        _accountId = p.accountId;
      }
      _snapshot = _sig();
    });
  }

  Future<void> _loadHistory() async {
    List<String> expC = [], expA = [], incC = [], incA = [];
    final repo = context.read<ExpenseRepository>();
    final incomes = context.read<IncomeRepository>();
    try {
      final list = await repo.getExpenses();
      list.sort((a, b) => b.date.compareTo(a.date));
      final recent = list.take(300);
      expC = [for (final e in recent) e.categoryKey];
      expA = [for (final e in recent) if (e.accountId != null) e.accountId!];
    } catch (_) {}
    try {
      final list = await incomes.getIncomes();
      list.sort((a, b) => b.date.compareTo(a.date));
      final recent = list.take(300);
      incC = [for (final i in recent) i.category];
      incA = [for (final i in recent) if (i.accountId != null) i.accountId!];
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _expHist = expC;
      _incHist = incC;
      _expAccHist = expA;
      _incAccHist = incA;
    });
  }

  @override
  void dispose() {
    _note.dispose();
    _att.discard().whenComplete(_att.dispose); // no-op after a commit
    _amountCtl.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  /// The user's own order (their rows, or the built-in names until the defaults are materialised).
  Future<void> _loadCatalog() async {
    final cats = context.read<CategoryRepository>();
    var exp = _expenseCats, inc = _incomeCats;
    try {
      exp = orderedCategoryNames(await cats.getCategories(type: 'expense'), 'expense');
      inc = orderedCategoryNames(await cats.getCategories(type: 'income'), 'income');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _expenseCats = exp;
      _incomeCats = inc;
      if (!_cats.contains(_category) && !_editing && !_drafting) _category = _cats.isEmpty ? null : _cats.first;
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
      _category = back != null && _cats.contains(back) ? back : (_cats.isEmpty || _drafting ? null : _cats.first); // a draft makes the user choose
    });
  }

  Future<String?> _create(String name) async {
    try {
      await context.read<CategoryRepository>().createCategory(name, _income ? 'income' : 'expense');
    } catch (_) {
      return 'Could not add it. Please try again.';
    }
    if (mounted) await _loadCatalog();
    return null;
  }

  Future<void> _manageCategories() async {
    await Navigator.of(context).pushNamed(AppRoutes.manageCatalog);
    if (!mounted) return;
    await _loadCatalog();
    if (mounted && !_cats.contains(_category) && !_editing && !_drafting) setState(() => _category = _cats.isEmpty ? null : _cats.first);
  }

  Future<void> _moreCategories() async {
    final kind = _income;
    final r = await showPickSheet(context,
        title: 'Choose a category',
        items: List.of(_cats),
        recent: recentItems(_cats, _catHist),
        selected: _category,
        noun: 'category',
        onCreate: _create,
        onManage: _manageCategories);
    if (r != null && mounted && kind == _income) {
      setState(() => _category = _cats.firstWhere((c) => c.toLowerCase() == r.toLowerCase(), orElse: () => r));
    }
  }

  Future<void> _close() async {
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Discard this entry?'),
          content: Text(_editing || _drafting ? 'Your changes to this transaction will be lost.' : 'The amount you entered has not been saved.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard')),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    await _att.discard();
    if (mounted) Navigator.of(context).pop(_drafting ? null : _added > 0);
  }

  Future<void> _voice() async {
    final saved = await startVoiceEntry(context);
    if (saved > 0 && mounted) Navigator.of(context).pop(true); // lists reload; the typed-in form is left behind on purpose
  }

  Future<void> _pickDate() async {
    final picked = await showDateSheet(context, initial: _date);
    if (picked != null && mounted) setState(() => _date = dayOnly(picked));
  }

  void _shiftDay(int d) => setState(() => _date = clampToToday(DateTime(_date.year, _date.month, _date.day + d), _today()));

  /// Returns true when saved.
  Future<bool> _commit() async {
    if (!_canSave) return false;
    setState(() => _saving = true);
    final note = _note.text.trim();
    final name = _category ?? '';
    String? savedId;
    final method = _accountId != null ? methodFor(accountById(_accounts, _accountId)) : _legacyMethod;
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
          receivingMethod: method,
          note: note.isEmpty ? null : note,
          accountId: _accountId,
          createdAt: now,
          updatedAt: now,
        );
        if (_editing) {
          if (await repo.updateIncome(built) == null) throw Exception('not saved');
        } else {
          savedId = (await repo.createIncome(built)).id;
        }
        if (_editing) savedId = _editingId;
        await _att.commit('income', savedId!);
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
          paymentMethod: method,
          note: note.isEmpty ? null : note,
          accountId: _accountId,
          createdAt: _createdAt ?? DateTime.now(),
          updatedAt: DateTime.now(),
        );
        final saved = _editing ? await repo.updateExpense(built) : await repo.createExpense(built);
        if (saved == null) throw Exception('not saved');
        await _att.commit('expense', saved.id);
        await setLastUsedAccountId(_accountId);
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

  /// Saves and stays: only the amount and note are cleared. The date (and category, account) are kept so a run of
  /// entries for one day needs no further taps. Focus is left exactly as it is: the keyboard never re-opens by itself.
  Future<void> _continue() async {
    final prefs = context.read<PreferencesService>();
    final amountText = prefs.formatMoney(_value);
    if (await _commit() && mounted) {
      HapticFeedback.lightImpact();
      setState(() {
        _amountCtl.clear();
        _note.clear();
        final old = _att;
        _att = AttachmentController(repository: context.read<LocalAttachmentRepository>());
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
        _added++;
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(duration: const Duration(milliseconds: 1400), content: Text('Saved $amountText. Add the next one.')));
    }
  }

  Future<void> _save() async {
    if (_drafting) {
      if (!_canSave) return;
      final note = _note.text.trim();
      Navigator.of(context).pop(DraftPrefill(
        income: _income && !_transfer,
        transfer: _transfer,
        amount: _value,
        category: _transfer ? null : _category,
        accountId: _accountId,
        fromId: _fromId,
        toId: _toId,
        date: _date,
        note: note,
      ));
      return;
    }
    if (await _commit() && mounted) Navigator.of(context).pop(true);
  }

  Widget _dateRow(PreferencesService prefs) {
    final today = _today();
    final theme = Theme.of(context);
    final canPrev = _date.isAfter(DateTime(2000));
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.rule(context)),
      ),
      child: Row(children: [
        IconButton(key: const ValueKey('date_prev'), tooltip: 'Previous day', icon: const Icon(Icons.chevron_left), onPressed: canPrev ? () => _shiftDay(-1) : null),
        Expanded(
          child: Semantics(
            button: true,
            label: 'Date, ${formatLongDate(_date)}. Tap to change',
            excludeSemantics: true,
            child: InkWell(
              key: const ValueKey('date_open'),
              borderRadius: BorderRadius.circular(12),
              onTap: _pickDate,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const Icon(Icons.calendar_today_outlined, size: 16, color: AppTheme.indigo),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        formatLongDate(_date, monthFirst: prefs.dateFormat == 'MM/DD/YYYY'),
                        key: const ValueKey('date_label'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                      ),
                    ),
                  ]),
                  Text(relativeDay(_date, today), style: theme.textTheme.bodySmall),
                ]),
              ),
            ),
          ),
        ),
        IconButton(key: const ValueKey('date_next'), tooltip: 'Next day', icon: const Icon(Icons.chevron_right), onPressed: _date.isBefore(today) ? () => _shiftDay(1) : null),
      ]),
    );
  }

  Widget _accountSection() {
    final quick = quickAccounts(_accounts, _accHist, _accountId);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_income ? 'Received in' : 'Account', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (_legacyMethod != null && _accountId == null)
          _Chip(key: const ValueKey('legacy_method_chip'), label: '${capitalize(_legacyMethod!)} (old)', on: true, onTap: () => _pickAccount(null)),
        for (final a in quick) _Chip(key: ValueKey('acc_chip_${a.id}'), label: a.name, on: a.id == _accountId, onTap: () => setState(() {
              _accountId = a.id;
              _legacyMethod = null;
            })),
        _Chip(
          key: const ValueKey('account_chip'),
          label: _accounts.isEmpty ? 'Add account' : (_accountId == null && _legacyMethod == null ? 'No account' : 'More'),
          on: false,
          icon: _accounts.isEmpty ? Icons.add : Icons.more_horiz,
          onTap: () => _pickAccount(null),
        ),
      ]),
    ]);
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

  /// Fixed top area of the sheet: drag handle, one compact row (close | mode switch | "N added"), then the amount on the gradient strip.
  Widget _header(String symbol) {
    const amountStyleSize = 46.0;
    return _clampScale(GestureDetector(
      behavior: HitTestBehavior.translucent,
      // Swiping the header down closes the sheet through the same unsaved-changes guard as every other dismiss path.
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) > 700) _close();
      },
      child: GradientHeader(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
        child: Column(children: [
          Container(key: const ValueKey('sheet_handle'), width: 40, height: 5, decoration: BoxDecoration(color: Colors.white.withOpacity(0.5), borderRadius: BorderRadius.circular(3))),
          const SizedBox(height: 8),
          // Three-part bar: equal side slots keep the mode switch exactly centred, whatever is on the sides.
          Row(children: [
            SizedBox(width: _kBarSide, child: Align(alignment: Alignment.centerLeft, child: _GlassButton(icon: Icons.close, label: 'Close', onTap: _close))),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 300),
                  child: _editing
                      ? FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(_transfer ? 'Edit transfer' : (_income ? 'Edit income' : 'Edit expense'), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                        )
                      : Container(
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
            ),
            SizedBox(
              width: _kBarSide,
              child: Align(
                alignment: Alignment.centerRight,
                child: _added == 0 && !_editing && !_drafting && (context.watch<VoiceService?>()?.available ?? false)
                    ? _GlassButton(key: const ValueKey('voice_mic'), icon: Icons.mic_none_rounded, label: 'Add by voice', onTap: _voice)
                    : _added > 0
                    ? Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                        decoration: BoxDecoration(color: Colors.white.withOpacity(0.2), borderRadius: BorderRadius.circular(12)),
                        child: FittedBox(fit: BoxFit.scaleDown, child: Text('$_added added', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700))),
                      )
                    : _editing && !_transfer && _editingId != null
                    ? _GlassButton(
                        key: const ValueKey('tx_history'),
                        icon: Icons.history,
                        label: 'History',
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ActivityLogScreen(txId: _editingId))))
                    : null,
              ),
            ),
          ]),
          const SizedBox(height: 10),
          Text(_transfer ? 'Transfer amount' : (_income ? 'Income amount' : 'Expense amount'), style: const TextStyle(color: Colors.white, fontSize: 13.5)),
          // One big tappable amount: tapping it opens the system decimal keyboard (never opened automatically).
          Center(child: IntrinsicWidth(child: ConstrainedBox(constraints: const BoxConstraints(minWidth: 110), child: TextField(
            key: const ValueKey('amount_field'),
            controller: _amountCtl,
            focusNode: _amountFocus,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.done,
            inputFormatters: const [AmountFormatter()],
            textAlign: TextAlign.center,
            cursorColor: Colors.white,
            style: AppTheme.amount(context, size: amountStyleSize, color: Colors.white),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 4),
              hintText: '0',
              hintStyle: AppTheme.amount(context, size: amountStyleSize, color: Colors.white54),
              prefixText: symbol,
              prefixStyle: AppTheme.amount(context, size: amountStyleSize, color: Colors.white),
            ),
          )))),
          ListenableBuilder(
            listenable: _amountFocus,
            builder: (_, __) => Text(_amountFocus.hasFocus || _amount != '0' ? '' : 'Tap the amount to type it', style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
          ),
        ]),
      ),
    ));
  }

  /// The same blocks in the same order for every mode: Category (or From/To) -> Date -> Account -> Note -> Photos.
  Widget _form(PreferencesService prefs) {
    final label = Theme.of(context).textTheme.titleSmall;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.topCenter,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topCenter, children: [...prev, if (cur != null) cur]),
            child: Column(
              key: ValueKey(_transfer),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _transfer
                  ? [Text('From and to', style: label), const SizedBox(height: 8), _transferAccounts(context, prefs)]
                  : [
                      Text('Category', style: label),
                      const SizedBox(height: 8),
                      CategoryGrid(quick: quickItems(_cats, const [], _category), selected: _category, onSelect: (c) => setState(() => _category = c), onMore: _moreCategories),
                    ],
            ),
          ),
          const SizedBox(height: 16),
          Text('Date', style: label),
          const SizedBox(height: 8),
          _dateRow(prefs),
          if (_date.isBefore(_today()) && !_drafting)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('New entries keep this date until you change it.', style: Theme.of(context).textTheme.bodySmall)),
          if (!_transfer) ...[
            const SizedBox(height: 16),
            _accountSection(),
          ],
          const SizedBox(height: 16),
          Text('Note', style: label),
          const SizedBox(height: 8),
          TextField(
            controller: _note,
            maxLength: 200,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: _transfer ? 'e.g. Cash to bank' : (_income ? 'e.g. December salary' : 'e.g. Lunch with team'), counterText: ''),
          ),
          if (!_transfer && !_drafting) ...[
            const SizedBox(height: 16),
            AttachmentField(controller: _att),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final dark = AppTheme.isDark(context);
    final canSave = _canSave;
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    final symbol = prefs.formatMoney(0).replaceAll(RegExp(r'[0-9.,]'), '');
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        body: LayoutBuilder(builder: (context, box) {
          // Short space (landscape, small phone with the keyboard up): the header scrolls with the form so the Save bar always fits.
          final tight = box.maxHeight < 480;
          return Column(children: [
            if (!tight) _header(symbol),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                children: [if (tight) _header(symbol), _form(prefs)],
              ),
            ),
            _clampScale(Container(
              padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + (typing ? 0 : MediaQuery.of(context).padding.bottom)),
              decoration: BoxDecoration(
                color: AppTheme.card(context),
                boxShadow: dark ? null : const [BoxShadow(color: Color(0x1414162B), blurRadius: 14, offset: Offset(0, -3))],
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  if (!_editing && !_drafting) ...[
                    Expanded(child: OutlinedButton(onPressed: canSave ? _continue : null, child: const Text('Continue'))),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: ElevatedButton(
                      onPressed: canSave ? _save : null,
                      child: _saving
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                          : Text(_drafting ? 'Done' : (_editing ? 'Save changes' : 'Save')),
                    ),
                  ),
                ]),
                if (!_editing && !_drafting && !typing) ...[
                  const SizedBox(height: 6),
                  Text('Continue saves this one and keeps the date for the next.', style: Theme.of(context).textTheme.labelSmall, textAlign: TextAlign.center),
                ],
              ]),
            )),
          ]);
        }),
      ),
    );
  }
}

/// The add/edit form as a modal bottom sheet over the current screen (about 94% tall, 100% while the keyboard is up,
/// centred and capped at the app width on tablets / unfolded foldables). Dragging is off on the route itself because a
/// route-level drag would bypass the unsaved-changes guard; the header handles the swipe-down instead.
Route<T> addSheetRoute<T>(RouteSettings settings, AddTransactionScreen screen) => ModalBottomSheetRoute<T>(
      settings: settings,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      barrierLabel: 'Close',
      constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
      builder: (context) => FractionallySizedBox(
        heightFactor: MediaQuery.viewInsetsOf(context).bottom > 0 ? 1 : 0.94,
        child: ClipRRect(borderRadius: const BorderRadius.vertical(top: Radius.circular(28)), child: screen),
      ),
    );

/// Width of the left and right slots of the top bar (equal, so the middle is truly centred).
const _kBarSide = 72.0;

class _GlassButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _GlassButton({super.key, required this.icon, required this.label, required this.onTap});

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
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
          ]),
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
