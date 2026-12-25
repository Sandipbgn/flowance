import 'package:uuid/uuid.dart';
import '../../models/account_model.dart';
import '../../models/expense_model.dart';
import '../../models/income_model.dart';
import '../../screens/add/add_form_logic.dart';
import '../../widgets/date_sheet.dart' show dayOnly, clampToToday;
import '../../widgets/ui.dart' show capitalize;
import '../repositories/expense_repository.dart';
import '../repositories/income_repository.dart';
import '../repositories/transfer_repository.dart';
import '../services/last_account.dart';
import 'voice_models.dart';

const kMaxVoiceAmount = 999999999.99;

/// A draft on the review screen: the server's guess turned into the app's own ids and then freely editable.
class ReviewItem {
  final VoiceDraft draft;
  VoiceKind kind;
  double amount;
  String? category; // name from the user's catalog, null until chosen
  DateTime date;
  String note;
  String? accountId, toAccountId; // expense/income: accountId; transfer: accountId = From, toAccountId = To
  bool checked = true;
  bool edited = false;
  final Set<String> warnings;

  ReviewItem({
    required this.draft,
    required this.kind,
    required this.amount,
    required this.category,
    required this.date,
    required this.note,
    required this.accountId,
    required this.toAccountId,
    required Set<String> warnings,
  }) : warnings = Set.of(warnings);

  String get id => draft.ref;

  /// Why this one cannot be saved yet, or null.
  String? get problem {
    if (!amount.isFinite || amount <= 0) return 'Enter the amount';
    if (amount > kMaxVoiceAmount) return 'The amount is too large';
    if (kind == VoiceKind.transfer) return validateTransfer(fromId: accountId, toId: toAccountId, amount: amount) == null ? null : 'Choose both accounts';
    return category == null ? 'Choose a category' : null;
  }

  bool get valid => problem == null;

  /// The server's BS date is shown only while the date is still the one it computed.
  bool get showsBs => draft.dateCalendar == 'BS' && draft.dateBs != null && draft.date != null && dayOnly(draft.date!) == date;
}

String? _matchName(List<String> names, String? wanted) {
  final w = wanted?.trim().toLowerCase();
  if (w == null || w.isEmpty) return null;
  for (final n in names) {
    if (n.toLowerCase() == w) return n;
  }
  return null;
}

Account? _matchAccount(List<Account> accounts, String? name) {
  final w = name?.trim().toLowerCase();
  if (w == null || w.isEmpty) return null;
  for (final a in activeAccounts(accounts)) {
    if (a.name.trim().toLowerCase() == w) return a;
  }
  return null;
}

/// Maps the server's drafts onto the user's own categories and accounts. Nothing is invented: an unknown category stays null
/// (the user must pick), an unknown account falls back to the usual default (last used, else Cash, else the only one).
List<ReviewItem> buildReviewItems(
  VoiceResult r, {
  required List<Account> accounts,
  required List<String> expenseCategories,
  required List<String> incomeCategories,
  required String? lastUsedAccountId,
  required DateTime today,
}) {
  final def = defaultAccount(accounts, lastUsedAccountId);
  return [
    for (final d in r.drafts)
      () {
        final warnings = Set.of(d.warnings);
        final names = d.kind == VoiceKind.income ? incomeCategories : expenseCategories;
        final transfer = d.kind == VoiceKind.transfer;
        final from = _matchAccount(accounts, d.account) ?? def;
        var to = transfer ? _matchAccount(accounts, d.toAccount) : null;
        if (to != null && to.id == from?.id) to = null;
        if (d.date == null) warnings.add('DATE_GUESSED');
        return ReviewItem(
          draft: d,
          kind: d.kind,
          amount: d.amount,
          category: transfer ? null : _matchName(names, d.category),
          date: clampToToday(d.date ?? today, today),
          note: d.note ?? '',
          accountId: from?.id,
          toAccountId: to?.id,
          warnings: warnings,
        );
      }()
  ];
}

class SavedRef {
  final VoiceKind kind;
  final String id;
  const SavedRef(this.kind, this.id);
}

class SaveOutcome {
  final List<SavedRef> saved;
  final List<ReviewItem> failed;
  const SaveOutcome(this.saved, this.failed);
}

/// Saves the checked, valid items one by one through the normal local repositories (so each one gets its outbox op and syncs
/// like any other entry). Same rules as the add form: description falls back to the category, method string = account name.
/// An item that throws is reported in [SaveOutcome.failed]; the others are still saved. No audio or transcript is involved.
Future<SaveOutcome> saveReviewItems(
  List<ReviewItem> items, {
  required List<Account> accounts,
  required ExpenseRepository expenses,
  required IncomeRepository incomes,
  required TransferRepository transfers,
  String source = 'voice', // history tag; the auto-save path passes 'voice-auto'
}) async {
  final batchId = const Uuid().v4(); // one history batch per save, so it can be reverted as one
  final saved = <SavedRef>[], failed = <ReviewItem>[];
  String? lastAccount;
  for (final it in items) {
    if (!it.checked || !it.valid) continue;
    final note = it.note.trim();
    final now = DateTime.now();
    try {
      switch (it.kind) {
        case VoiceKind.transfer:
          final t = await transfers.createTransfer(fromAccountId: it.accountId!, toAccountId: it.toAccountId!, amount: it.amount, date: it.date, note: note);
          saved.add(SavedRef(VoiceKind.transfer, t.id));
          lastAccount = it.accountId;
        case VoiceKind.income:
          final name = it.category!;
          final method = methodFor(accountById(accounts, it.accountId));
          final i = await incomes.createIncome(Income(
            id: '',
            amount: it.amount,
            description: note.isEmpty ? capitalize(name) : note,
            category: name,
            date: it.date,
            receivingMethod: method,
            note: note.isEmpty ? null : note,
            accountId: it.accountId,
            createdAt: now,
            updatedAt: now,
          ), source: source, batchId: batchId);
          saved.add(SavedRef(VoiceKind.income, i.id));
          lastAccount = it.accountId ?? lastAccount;
        case VoiceKind.expense:
          final name = it.category!;
          final (cat, custom) = Expense.parseCategory(name);
          final e = await expenses.createExpense(Expense(
            id: '',
            amount: it.amount,
            description: note.isEmpty ? capitalize(name) : note,
            category: cat,
            customCategory: custom,
            date: it.date,
            paymentMethod: methodFor(accountById(accounts, it.accountId)),
            note: note.isEmpty ? null : note,
            accountId: it.accountId,
            createdAt: now,
            updatedAt: now,
          ), source: source, batchId: batchId);
          if (e == null) throw Exception('not saved');
          saved.add(SavedRef(VoiceKind.expense, e.id));
          lastAccount = it.accountId ?? lastAccount;
      }
    } catch (_) {
      failed.add(it);
    }
  }
  if (lastAccount != null) await setLastUsedAccountId(lastAccount);
  return SaveOutcome(saved, failed);
}

/// Deletes exactly [refs] (the ids created by one save). Returns how many were removed.
Future<int> undoSaved(
  List<SavedRef> refs, {
  required ExpenseRepository expenses,
  required IncomeRepository incomes,
  required TransferRepository transfers,
}) async {
  var n = 0;
  for (final r in refs) {
    try {
      final ok = switch (r.kind) {
        VoiceKind.expense => await expenses.deleteExpense(r.id),
        VoiceKind.income => await incomes.deleteIncome(r.id),
        VoiceKind.transfer => await transfers.deleteTransfer(r.id),
      };
      if (ok) n++;
    } catch (_) {}
  }
  return n;
}
