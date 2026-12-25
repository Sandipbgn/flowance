import '../../screens/add/add_form_logic.dart' show orderedCategoryNames;
import '../repositories/account_repository.dart';
import '../repositories/catalog_repository.dart';
import '../repositories/expense_repository.dart';
import '../repositories/income_repository.dart';
import '../repositories/transfer_repository.dart';
import '../services/last_account.dart';
import 'voice_drafts.dart';
import 'voice_models.dart';
import 'voice_note.dart';

const kVoiceFallbackCategory = 'Other';

/// A draft is safe to save without anyone looking when: kind is known (always true after parsing), the amount is a real
/// number the model was sure about (not AMOUNT_UNCLEAR), it has a date it understood, and a transfer names two different
/// accounts. A missing category is not a reason to wait: it becomes "Other". Everything else stays in the inbox.
/// Unticks the others and fills the fallback category; returns how many will be saved.
int selectAutoSaveItems(List<ReviewItem> items) {
  var n = 0;
  for (final it in items) {
    final d = it.draft;
    final ok = !d.warnings.contains('AMOUNT_UNCLEAR') && d.amount > 0 && d.date != null && (it.kind == VoiceKind.transfer ? it.problem == null : true);
    if (ok && it.kind != VoiceKind.transfer && it.category == null) it.category = kVoiceFallbackCategory;
    it.checked = ok && it.valid;
    if (it.checked) n++;
  }
  return n;
}

/// The queue's [VoiceQueue.autoSave]: turns the safe drafts of [note] into transactions and returns their refs.
/// ponytail: the ONE call site where voice-auto writes transactions (the history log tags its source here).
Future<List<String>> autoSaveVoiceNote(
  VoiceNote note, {
  required AccountRepository accounts,
  required CategoryRepository categories,
  required ExpenseRepository expenses,
  required IncomeRepository incomes,
  required TransferRepository transfers,
}) async {
  final r = note.result;
  if (r == null) return const [];
  final accs = await accounts.getAccounts();
  var exp = <String>[], inc = <String>[];
  try {
    exp = orderedCategoryNames(await categories.getCategories(type: 'expense'), 'expense');
    inc = orderedCategoryNames(await categories.getCategories(type: 'income'), 'income');
  } catch (_) {}
  final d = note.recordedAt;
  final items = buildReviewItems(r, accounts: accs, expenseCategories: exp, incomeCategories: inc, lastUsedAccountId: await lastUsedAccountId(), today: DateTime(d.year, d.month, d.day));
  if (selectAutoSaveItems(items) == 0) return const [];
  final out = await saveReviewItems(items, accounts: accs, expenses: expenses, incomes: incomes, transfers: transfers, source: 'voice-auto');
  final failed = out.failed.map((i) => i.id).toSet();
  return [for (final i in items) if (i.checked && !failed.contains(i.id)) i.id];
}
