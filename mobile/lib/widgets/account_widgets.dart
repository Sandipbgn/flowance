import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/constants/app_theme.dart';
import '../core/repositories/account_repository.dart';
import '../models/account_model.dart';
import 'ui.dart';

({IconData icon, Color color, String label}) accountVisual(AccountType t) => switch (t) {
      AccountType.cash => (icon: Icons.payments_outlined, color: AppTheme.secondaryColor, label: 'Cash'),
      AccountType.bank => (icon: Icons.account_balance_outlined, color: AppTheme.transportColor, label: 'Bank'),
      AccountType.wallet => (icon: Icons.account_balance_wallet_outlined, color: AppTheme.entertainmentColor, label: 'Wallet'),
      AccountType.card => (icon: Icons.credit_card_outlined, color: AppTheme.foodColor, label: 'Card'),
      AccountType.other => (icon: Icons.savings_outlined, color: AppTheme.otherColor, label: 'Other'),
    };

class AccountTile extends StatelessWidget {
  final Account account;
  final String subtitle;
  final String balance;
  final bool selected;
  final VoidCallback? onTap;
  const AccountTile({super.key, required this.account, required this.subtitle, required this.balance, this.selected = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final v = accountVisual(account.type);
    final neg = account.balance < 0;
    return ListTile(
      key: ValueKey('acc_${account.id}'),
      minTileHeight: 56,
      onTap: onTap,
      leading: IconTile(icon: v.icon, color: v.color, size: 40),
      title: Text(account.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w600)),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: selected
          ? const Icon(Icons.check_circle, color: AppTheme.indigo)
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(balance, style: AppTheme.amount(context, size: 14.5, color: neg ? AppTheme.money(context, income: false) : null)),
              ),
            ),
    );
  }
}

/// Result of [showAccountPicker]: null = dismissed; `account == null` = "No account" chosen.
typedef AccountPick = ({Account? account});

/// Searchable account sheet with an inline "Add account". Archived accounts are not offered.
Future<AccountPick?> showAccountPicker(
  BuildContext context, {
  required List<Account> accounts,
  required String? selectedId,
  required String title,
  required String Function(num) fmt,
  String? excludeId,
  bool allowNone = false,
}) =>
    showModalBottomSheet<AccountPick>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: AppTheme.card(context),
      builder: (_) => _PickerSheet(all: accounts, selectedId: selectedId, title: title, fmt: fmt, excludeId: excludeId, allowNone: allowNone),
    );

class _PickerSheet extends StatefulWidget {
  final List<Account> all;
  final String? selectedId, excludeId;
  final String title;
  final String Function(num) fmt;
  final bool allowNone;
  const _PickerSheet({required this.all, required this.selectedId, required this.title, required this.fmt, required this.excludeId, required this.allowNone});

  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final created = await showAccountEditor(context, existing: widget.all);
    if (created != null && mounted) Navigator.of(context).pop((account: created));
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim().toLowerCase();
    final list = activeAccounts(widget.all).where((a) => a.id != widget.excludeId && a.name.toLowerCase().contains(q)).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (context, scroll) => Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(alignment: Alignment.centerLeft, child: Text(widget.title, style: Theme.of(context).textTheme.titleLarge)),
          ),
          if (widget.all.length > 6)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: TextField(inputFormatters: [LengthLimitingTextInputFormatter(100)],
                controller: _q,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(hintText: 'Search accounts', prefixIcon: Icon(Icons.search), isDense: true),
              ),
            ),
          Expanded(
            child: ListView(controller: scroll, padding: const EdgeInsets.only(bottom: 8), children: [
              if (widget.allowNone && q.isEmpty)
                ListTile(
                  key: const ValueKey('acc_none'),
                  minTileHeight: 56,
                  leading: const IconTile(icon: Icons.block, color: AppTheme.otherColor, size: 40),
                  title: const Text('No account'),
                  trailing: widget.selectedId == null ? const Icon(Icons.check_circle, color: AppTheme.indigo) : null,
                  onTap: () => Navigator.of(context).pop((account: null)),
                ),
              for (final a in list)
                AccountTile(
                  account: a,
                  subtitle: accountVisual(a.type).label,
                  balance: widget.fmt(a.balance),
                  selected: a.id == widget.selectedId,
                  onTap: () => Navigator.of(context).pop((account: a)),
                ),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                  child: Text(q.isEmpty ? 'No other accounts yet.' : 'No account matches "${_q.text.trim()}".', textAlign: TextAlign.center, style: TextStyle(color: AppTheme.sub(context))),
                ),
            ]),
          ),
          SafeArea(
            top: false,
            child: ListTile(
              key: const ValueKey('acc_add'),
              minTileHeight: 56,
              leading: const Icon(Icons.add_circle_outline, color: AppTheme.indigo),
              title: const Text('Add account', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.indigo)),
              onTap: _add,
            ),
          ),
        ]),
      ),
    );
  }
}

/// Create (edit == null) or edit an account. Returns the saved account, or null if nothing changed.
/// Works offline (local write + outbox). When editing it also offers Archive/Restore and Delete
/// (archive is suggested when the account has transactions).
Future<Account?> showAccountEditor(BuildContext context, {required List<Account> existing, Account? edit}) =>
    showModalBottomSheet<Account>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _EditorSheet(existing: existing, edit: edit),
    );

class _Handled implements Exception {
  const _Handled();
}

class _EditorSheet extends StatefulWidget {
  final List<Account> existing;
  final Account? edit;
  const _EditorSheet({required this.existing, required this.edit});

  @override
  State<_EditorSheet> createState() => _EditorSheetState();
}

class _EditorSheetState extends State<_EditorSheet> {
  late final _name = TextEditingController(text: widget.edit?.name);
  late final _opening = TextEditingController(
      text: widget.edit == null || widget.edit!.openingBalance == 0 ? '' : widget.edit!.openingBalance.toString().replaceAll(RegExp(r'\.0$'), ''));
  late AccountType _type = widget.edit?.type ?? AccountType.bank;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _opening.dispose();
    super.dispose();
  }

  Future<void> _run(Future<Account?> Function(AccountRepository repo) job) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = context.read<AccountRepository>();
    try {
      final r = await job(repo);
      if (mounted) Navigator.of(context).pop(r);
    } on _Handled {
      // message already shown
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save. Please try again.');
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  void _save() {
    final bad = validateAccountName(_name.text, widget.existing, exceptId: widget.edit?.id);
    final opening = parseOpeningBalance(_opening.text);
    if (bad != null) return setState(() => _error = bad);
    if (opening == null) return setState(() => _error = 'Opening balance must be a number from 0 up.');
    final name = _name.text.trim();
    final e = widget.edit;
    _run((repo) async {
      if (e == null) return repo.createAccount(name: name, type: _type, openingBalance: opening);
      return await repo.updateAccount(e.id, name: name, type: _type, openingBalance: opening) ?? (throw StateError('gone'));
    });
  }

  void _archive(bool archived) {
    final e = widget.edit!;
    _run((repo) async => await repo.updateAccount(e.id, archived: archived) ?? (throw StateError('gone')));
  }

  Future<void> _delete() async {
    final e = widget.edit!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${e.name}?'),
        content: const Text('This can\'t be undone. Accounts with transactions can only be archived.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Delete', style: TextStyle(color: AppTheme.money(c, income: false)))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run((repo) async {
      if (!await repo.deleteAccount(e.id)) {
        // ponytail: false also means "already gone"; the message is still right for the common case.
        if (mounted) setState(() => _error = '${e.name} has transactions, so it can\'t be deleted. Archive it instead.');
        throw const _Handled();
      }
      return e;
    });
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.edit;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(e == null ? 'Add account' : 'Edit account', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('acc_name'),
            controller: _name,
            maxLength: kMaxAccountName,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() => _error = null),
            decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Everyday bank', counterText: ''),
          ),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final t in AccountType.values)
              ChoiceChip(
                avatar: Icon(accountVisual(t).icon, size: 18),
                label: Text(accountVisual(t).label),
                selected: _type == t,
                onSelected: (_) => setState(() => _type = t),
              ),
          ]),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('acc_opening'),
            controller: _opening,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() => _error = null),
            decoration: const InputDecoration(labelText: 'Opening balance', hintText: '0'),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: AppTheme.errorColor, fontSize: 13))),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _save,
              child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : Text(e == null ? 'Add account' : 'Save changes'),
            ),
          ),
          if (e != null) ...[
            const SizedBox(height: 4),
            Row(children: [
              TextButton(onPressed: _busy ? null : () => _archive(!e.archived), child: Text(e.archived ? 'Restore account' : 'Archive account')),
              const Spacer(),
              TextButton(onPressed: _busy ? null : _delete, child: Text('Delete', style: TextStyle(color: AppTheme.money(context, income: false)))),
            ]),
          ],
        ]),
      ),
    );
  }
}
