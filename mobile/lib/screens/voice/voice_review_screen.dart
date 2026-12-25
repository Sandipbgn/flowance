import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/repositories/catalog_repository.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/repositories/income_repository.dart';
import '../../core/repositories/transfer_repository.dart';
import '../../core/services/last_account.dart';
import '../../core/services/preferences_service.dart';
import '../../core/voice/voice_drafts.dart';
import '../../core/voice/voice_models.dart';
import '../../models/account_model.dart';
import '../../widgets/date_sheet.dart';
import '../../widgets/ui.dart';
import '../add/add_form_logic.dart' show orderedCategoryNames;
import '../add/add_transaction_screen.dart';

/// Header of the review screen for a note that was recorded while offline.
String offlineHeader(DateTime recordedAt) => 'You recorded this on ${fmtVoiceMoment(recordedAt)} while offline.';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "25 Dec, 6:36 pm"
String fmtVoiceMoment(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '${t.day} ${_months[t.month - 1]}, $h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'am' : 'pm'}';
}

/// One plain-language line per warning code (the server's codes are never shown).
String warningText(String code, ReviewItem it) => switch (code) {
      'DATE_GUESSED' => 'Day only, month guessed. Check the date.',
      'CATEGORY_GUESSED' => 'The category is a guess. Check it.',
      'AMOUNT_UNCLEAR' => 'The amount was hard to hear. Check it.',
      'ACCOUNT_GUESSED' => 'The account is a guess. Check it.',
      'FUNDED_BY_PREVIOUS' => 'You said this was paid out of an earlier amount. It is saved as its own entry; the earlier one does not change.',
      'CURRENCY_MENTIONED' => 'You mentioned ${it.draft.currencyMentioned ?? 'another currency'}. Nothing was converted. Check that the amount is in your currency.',
      _ => '',
    };

String globalWarningText(String code) => switch (code) {
      'NOISY_AUDIO' => 'The recording was noisy. Please check every item carefully.',
      'TRUNCATED' => 'The note was cut off at the time limit. Later items may be missing.',
      _ => '',
    };

/// The heart of voice entry: every draft as a card that can be ticked, edited, removed. Nothing is saved until the sticky
/// bar is pressed, and only ticked, valid cards are saved.
class VoiceReviewScreen extends StatefulWidget {
  final VoiceResult result;

  /// Set for a note that was recorded earlier (offline): dates are read relative to this moment and the header says so.
  final DateTime? recordedAt;

  /// Called with the draft refs that were saved when a save only partly worked, so the inbox does not save them again.
  final void Function(Set<String> refs)? onPartialSave;
  const VoiceReviewScreen({super.key, required this.result, this.recordedAt, this.onPartialSave});

  @override
  State<VoiceReviewScreen> createState() => _VoiceReviewScreenState();
}

class _VoiceReviewScreenState extends State<VoiceReviewScreen> {
  List<ReviewItem> _items = [];
  List<Account> _accounts = [];
  List<String> _expenseCats = [], _incomeCats = [];
  bool _loaded = false, _saving = false, _removedAny = false, _showHeard = false;
  final List<SavedRef> _saved = []; // from earlier partial saves, so one Undo covers everything

  bool get _hasEdits => _removedAny || _items.any((i) => i.edited || !i.checked);
  Iterable<ReviewItem> get _checked => _items.where((i) => i.checked);
  bool get _canSave => !_saving && _loaded && _checked.isNotEmpty && _checked.every((i) => i.valid);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final accountRepo = context.read<AccountRepository>();
    final cats = context.read<CategoryRepository>();
    final accounts = await accountRepo.getAccounts();
    var exp = <String>[], inc = <String>[];
    try {
      exp = orderedCategoryNames(await cats.getCategories(type: 'expense'), 'expense');
      inc = orderedCategoryNames(await cats.getCategories(type: 'income'), 'income');
    } catch (_) {}
    final last = await lastUsedAccountId();
    if (!mounted) return;
    final n = widget.recordedAt ?? DateTime.now();
    setState(() {
      _accounts = accounts;
      _expenseCats = exp;
      _incomeCats = inc;
      _items = buildReviewItems(widget.result, accounts: accounts, expenseCategories: exp, incomeCategories: inc, lastUsedAccountId: last, today: DateTime(n.year, n.month, n.day));
      _loaded = true;
    });
  }

  String _accName(String? id) => accountById(_accounts, id)?.name ?? 'No account';

  Future<void> _edit(ReviewItem it) async {
    final accountRepo = context.read<AccountRepository>();
    final p = await Navigator.of(context).push<DraftPrefill>(addSheetRoute<DraftPrefill>(
      const RouteSettings(name: '/voice/edit'),
      AddTransactionScreen(
        prefill: DraftPrefill(
          income: it.kind == VoiceKind.income,
          transfer: it.kind == VoiceKind.transfer,
          amount: it.amount,
          category: it.category,
          accountId: it.kind == VoiceKind.transfer ? null : it.accountId,
          fromId: it.kind == VoiceKind.transfer ? it.accountId : null,
          toId: it.toAccountId,
          date: it.date,
          note: it.note,
        ),
      ),
    ));
    if (p == null || !mounted) return;
    setState(() {
      final kind = p.transfer ? VoiceKind.transfer : (p.income ? VoiceKind.income : VoiceKind.expense);
      // The user looked at it and changed it: the matching warning has done its job.
      if (p.amount != it.amount) it.warnings.removeAll(['AMOUNT_UNCLEAR', 'CURRENCY_MENTIONED']);
      if (p.date != it.date) it.warnings.remove('DATE_GUESSED');
      if (p.category != it.category || kind != it.kind) it.warnings.remove('CATEGORY_GUESSED');
      final newAcc = kind == VoiceKind.transfer ? p.fromId : p.accountId;
      if (newAcc != it.accountId) it.warnings.remove('ACCOUNT_GUESSED');
      it.kind = kind;
      it.amount = p.amount;
      it.category = p.category;
      it.date = p.date;
      it.note = p.note;
      it.accountId = newAcc;
      it.toAccountId = kind == VoiceKind.transfer ? p.toId : null;
      it.edited = true;
    });
    // The editor may have created accounts or categories: pick them up for the card labels.
    final accounts = await accountRepo.getAccounts();
    if (mounted) setState(() => _accounts = accounts);
  }

  Future<void> _createSuggested(ReviewItem it) async {
    final name = it.draft.suggestedNewCategory;
    if (name == null) return;
    try {
      final c = await context.read<CategoryRepository>().createCategory(name, it.kind == VoiceKind.income ? 'income' : 'expense');
      if (!mounted) return;
      setState(() {
        final list = it.kind == VoiceKind.income ? _incomeCats : _expenseCats;
        if (!list.contains(c.name)) list.add(c.name);
        it.category = c.name;
        it.warnings.remove('CATEGORY_GUESSED');
        it.edited = true;
      });
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not add the category. Please try again.')));
    }
  }

  void _remove(ReviewItem it) {
    final i = _items.indexOf(it);
    setState(() {
      _items.remove(it);
      _removedAny = true;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('Removed'),
        action: SnackBarAction(label: 'Undo', onPressed: () => mounted ? setState(() => _items.insert(i.clamp(0, _items.length), it)) : null),
      ));
  }

  Future<void> _save() async {
    if (!_canSave) return;
    final expenses = context.read<ExpenseRepository>();
    final incomes = context.read<IncomeRepository>();
    final transfers = context.read<TransferRepository>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    final out = await saveReviewItems(_items, accounts: _accounts, expenses: expenses, incomes: incomes, transfers: transfers);
    _saved.addAll(out.saved);
    if (out.failed.isNotEmpty && out.saved.isNotEmpty) {
      widget.onPartialSave?.call({for (final i in _items) if (i.checked && i.valid && !out.failed.contains(i)) i.id});
    }
    if (!mounted) return;
    if (out.failed.isNotEmpty) {
      setState(() {
        _saving = false;
        _items.removeWhere((i) => i.checked && i.valid && !out.failed.contains(i)); // the saved ones leave the list
        _removedAny = true;
      });
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Saved ${out.saved.length}. ${out.failed.length} could not be saved: try again.')));
      return;
    }
    final refs = List.of(_saved);
    final n = refs.length;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 10),
        content: Text('Saved $n transaction${n == 1 ? '' : 's'}'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            final removed = await undoSaved(refs, expenses: expenses, incomes: incomes, transfers: transfers);
            messenger
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(content: Text(removed == n ? 'Undone' : 'Removed $removed of $n')));
          },
        ),
      ));
    Navigator.of(context).pop(n);
  }

  Future<void> _leave() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard these transactions?'),
        content: const Text('Nothing has been saved yet. Your changes will be lost.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard')),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop(0);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final t = Theme.of(context).textTheme;
    final r = widget.result;
    final checked = _checked.length;
    final blocked = _checked.where((i) => !i.valid).length;
    return PopScope(
      canPop: !_hasEdits && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Check your transactions'),
          leading: IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).maybePop()),
        ),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (widget.recordedAt != null) ...[
                    Text(offlineHeader(widget.recordedAt!), key: const ValueKey('offline_header'), style: t.titleSmall),
                    const SizedBox(height: 6),
                  ],
                  Text('Nothing is saved until you tap Save. Tap a card to change anything.', style: t.bodyMedium),
                  const SizedBox(height: 12),
                  for (final w in r.warnings)
                    if (globalWarningText(w).isNotEmpty) _Banner(text: globalWarningText(w)),
                  if (r.transcript.trim().isNotEmpty) _Heard(text: r.transcript.trim(), open: _showHeard, onToggle: () => setState(() => _showHeard = !_showHeard)),
                  const SizedBox(height: 12),
                  if (_items.isEmpty) _Empty(noTransactions: r.drafts.isEmpty),
                  for (final it in _items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Dismissible(
                        key: ValueKey('dismiss_${it.id}'),
                        direction: DismissDirection.endToStart,
                        onDismissed: (_) => _remove(it),
                        background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 20),
                          decoration: BoxDecoration(color: AppTheme.errorColor, borderRadius: BorderRadius.circular(20)),
                          child: const Icon(Icons.delete_outline, color: Colors.white),
                        ),
                        child: _DraftCard(
                          item: it,
                          prefs: prefs,
                          accName: _accName,
                          onTap: () => _edit(it),
                          onChecked: (v) => setState(() => it.checked = v),
                          onDelete: () => _remove(it),
                          onCreateCategory: () => _createSuggested(it),
                        ),
                      ),
                    ),
                ],
              ),
        bottomNavigationBar: !_loaded
            ? null
            : Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.of(context).padding.bottom),
                decoration: BoxDecoration(color: AppTheme.card(context), boxShadow: AppTheme.isDark(context) ? null : const [BoxShadow(color: Color(0x1414162B), blurRadius: 14, offset: Offset(0, -3))]),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (blocked > 0)
                    Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(blocked == 1 ? 'Finish the highlighted card, or untick it.' : 'Finish the $blocked highlighted cards, or untick them.', key: const ValueKey('save_hint'), style: t.bodySmall?.copyWith(color: AppTheme.errorColor, fontWeight: FontWeight.w600), textAlign: TextAlign.center)),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      key: const ValueKey('voice_save'),
                      onPressed: _canSave ? _save : null,
                      child: _saving
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                          : Text(checked == 1 ? 'Save 1 transaction' : 'Save $checked transactions'),
                    ),
                  ),
                ]),
              ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final String text;
  const _Banner({required this.text});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppTheme.warningColor.withOpacity(0.14), borderRadius: BorderRadius.circular(14)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.graphic_eq, size: 18, color: AppTheme.warningColor),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
        ]),
      );
}

class _Heard extends StatelessWidget {
  final String text;
  final bool open;
  final VoidCallback onToggle;
  const _Heard({required this.text, required this.open, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return FlowCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          key: const ValueKey('heard_toggle'),
          onTap: onToggle,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(children: [
              const Icon(Icons.hearing, size: 20, color: AppTheme.indigo),
              const SizedBox(width: 10),
              Expanded(child: Text('What I heard', style: t.titleSmall)),
              Icon(open ? Icons.expand_less : Icons.expand_more),
            ]),
          ),
        ),
        if (open) Padding(padding: const EdgeInsets.only(bottom: 12), child: SelectableText(text, key: const ValueKey('heard_text'), style: t.bodyMedium)),
      ]),
    );
  }
}

class _Empty extends StatelessWidget {
  final bool noTransactions;
  const _Empty({required this.noTransactions});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Column(children: [
          const Icon(Icons.search_off_rounded, size: 44),
          const SizedBox(height: 10),
          Text(noTransactions ? 'I did not hear any transactions.' : 'Nothing left to save.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(noTransactions ? 'Close this and try again. Say the amount, what it was for, and the day.' : 'Close this screen to go back.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        ]),
      );
}

class _DraftCard extends StatelessWidget {
  final ReviewItem item;
  final PreferencesService prefs;
  final String Function(String?) accName;
  final VoidCallback onTap, onDelete, onCreateCategory;
  final ValueChanged<bool> onChecked;
  const _DraftCard({required this.item, required this.prefs, required this.accName, required this.onTap, required this.onDelete, required this.onCreateCategory, required this.onChecked});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final it = item;
    final income = it.kind == VoiceKind.income;
    final problem = it.checked ? it.problem : null;
    final warnings = [for (final w in it.warnings) if (warningText(w, it).isNotEmpty) w];
    final accent = problem != null ? AppTheme.errorColor : (warnings.isNotEmpty ? AppTheme.warningColor : null);
    final kindLabel = switch (it.kind) { VoiceKind.expense => 'Expense', VoiceKind.income => 'Income', VoiceKind.transfer => 'Transfer' };
    final kindColor = switch (it.kind) { VoiceKind.expense => AppTheme.money(context, income: false), VoiceKind.income => AppTheme.money(context, income: true), VoiceKind.transfer => AppTheme.indigo };
    final v = catVisual(it.category);
    final dim = it.checked ? 1.0 : 0.5;
    final suggestion = it.category == null && it.kind != VoiceKind.transfer ? it.draft.suggestedNewCategory : null;
    return Container(
      key: ValueKey('card_${it.id}'),
      decoration: BoxDecoration(
        color: AppTheme.card(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent ?? AppTheme.rule(context), width: accent == null ? 1 : 1.6),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Semantics(
                  label: 'Include this $kindLabel',
                  child: Checkbox(key: ValueKey('check_${it.id}'), value: it.checked, onChanged: (v) => onChecked(v ?? false)),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: kindColor.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
                  child: Text(kindLabel, style: TextStyle(color: kindColor, fontWeight: FontWeight.w700, fontSize: 12.5)),
                ),
                const Spacer(),
                IconButton(key: ValueKey('delete_${it.id}'), tooltip: 'Remove', icon: const Icon(Icons.delete_outline), onPressed: onDelete),
              ]),
              Opacity(
                opacity: dim,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(it.amount > 0 ? prefs.formatMoney(it.amount) : 'Amount?', key: ValueKey('amount_${it.id}'), style: AppTheme.amount(context, size: 30, color: it.amount > 0 ? (it.kind == VoiceKind.transfer ? null : AppTheme.money(context, income: income)) : AppTheme.errorColor)),
                    ),
                    const SizedBox(height: 10),
                    if (it.kind == VoiceKind.transfer)
                      _Line(icon: Icons.swap_horiz, child: Text('${accName(it.accountId)}  →  ${it.toAccountId == null ? 'Choose account' : accName(it.toAccountId)}', style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600, color: it.toAccountId == null || it.accountId == null ? AppTheme.errorColor : null)))
                    else ...[
                      Row(children: [
                        IconTile(icon: it.category == null ? Icons.help_outline : v.icon, color: it.category == null ? AppTheme.errorColor : v.color, size: 32),
                        const SizedBox(width: 10),
                        Expanded(child: Text(it.category == null ? 'Choose a category' : capitalize(it.category!), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700, color: it.category == null ? AppTheme.errorColor : null))),
                      ]),
                      const SizedBox(height: 6),
                      _Line(icon: Icons.account_balance_wallet_outlined, child: Text(accName(it.accountId), style: t.bodyMedium)),
                    ],
                    const SizedBox(height: 6),
                    _Line(
                      icon: Icons.calendar_today_outlined,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(formatLongDate(it.date, monthFirst: prefs.dateFormat == 'MM/DD/YYYY'), key: ValueKey('date_${it.id}'), style: t.bodyMedium),
                        if (it.showsBs) Text('BS ${it.draft.dateBs}${it.draft.dateText == null ? '' : '  ·  you said "${it.draft.dateText}"'}', key: ValueKey('bs_${it.id}'), style: t.bodySmall),
                      ]),
                    ),
                    if (it.note.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      _Line(icon: Icons.notes, child: Text(it.note.trim(), maxLines: 3, overflow: TextOverflow.ellipsis, style: t.bodyMedium)),
                    ],
                  ]),
                ),
              ),
              if (suggestion != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 10, 0, 0),
                  child: OutlinedButton.icon(
                    key: ValueKey('create_cat_${it.id}'),
                    onPressed: onCreateCategory,
                    icon: const Icon(Icons.add, size: 18),
                    label: Text('Create category "$suggestion" and use it'),
                  ),
                ),
              if (problem != null)
                Padding(padding: const EdgeInsets.fromLTRB(12, 10, 0, 0), child: Text(problem, key: ValueKey('problem_${it.id}'), style: t.bodySmall?.copyWith(color: AppTheme.errorColor, fontWeight: FontWeight.w700))),
              for (final w in warnings)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 0, 0),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.warning_amber_rounded, size: 18, color: AppTheme.warningColor),
                    const SizedBox(width: 6),
                    Expanded(child: Text(warningText(w, it), key: ValueKey('warn_${w}_${it.id}'), style: t.bodySmall?.copyWith(fontWeight: FontWeight.w600))),
                  ]),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  final IconData icon;
  final Widget child;
  const _Line({required this.icon, required this.child});
  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 18, color: AppTheme.sub(context))),
        const SizedBox(width: 10),
        Expanded(child: child),
      ]);
}
