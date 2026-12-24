import 'package:flutter/services.dart';
import '../../models/account_model.dart';
import '../../models/catalog_models.dart';
import '../../widgets/category_picker.dart' show usageOrder;

/// Keypad rule (kept as the single source of truth for amount text): digits append (max 9 integer digits,
/// 2 decimals), '.' once ('.' first gives 0.), 'b' deletes, a lone 0 is replaced.
String applyKey(String a, String k) {
  if (k == 'b') return a.length > 1 ? a.substring(0, a.length - 1) : '0';
  if (k == '.') return a.contains('.') ? a : '$a.';
  if (a == '0') return k;
  if (!a.contains('.') && a.length >= 9) return a;
  if (a.contains('.') && a.split('.')[1].length >= 2) return a;
  return a + k;
}

/// What the amount field may hold, given whatever was typed or pasted. Folds every character through [applyKey]
/// (',' counts as '.', anything else is dropped), so typing and pasting obey the same rules. '' when nothing is left.
String sanitizeAmount(String raw) {
  final keys = raw.replaceAll(',', '.').split('').where((c) => c == '.' || RegExp(r'[0-9]').hasMatch(c));
  if (keys.isEmpty) return '';
  return keys.fold('0', applyKey);
}

class AmountFormatter extends TextInputFormatter {
  const AmountFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = sanitizeAmount(newValue.text);
    if (t == newValue.text) return newValue;
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

/// The amount as stored in the form state ('0' when empty).
String amountState(String fieldText) => sanitizeAmount(fieldText).isEmpty ? '0' : sanitizeAmount(fieldText);

bool isCashAccount(Account a) => a.type == AccountType.cash || a.name.trim().toLowerCase() == 'cash';

/// Up to [max] active accounts for the quick chips: most used first (history = account ids, newest first), then
/// the remaining ones in their given order. Cash is always pinned (so "paid cash this once" is one tap) and the
/// [selectedId] is always visible; both replace the least used chip.
List<Account> quickAccounts(List<Account> all, List<String> history, String? selectedId, {int max = 3}) {
  final active = activeAccounts(all);
  final ranked = usageOrder(history).map((id) => accountById(active, id)).whereType<Account>().toList();
  final out = [...ranked, ...active.where((a) => !ranked.contains(a))].take(max).toList();
  void pin(Account? a) {
    if (a == null || out.contains(a)) return;
    final keep = [for (final o in out) if (o.id == selectedId || isCashAccount(o)) o];
    final drop = out.lastWhere((o) => !keep.contains(o), orElse: () => out.last);
    out.length < max ? out.add(a) : out[out.indexOf(drop)] = a;
  }

  pin(active.where(isCashAccount).firstOrNull);
  pin(accountById(active, selectedId));
  return out;
}

/// The legacy method string (paymentMethod / receivingMethod) for the chosen account.
String? methodFor(Account? a) => a?.name.trim().toLowerCase();

/// An old row without an account but with a method string: the account of that name, if there is one.
Account? accountForMethod(List<Account> all, String? method) {
  final m = method?.trim().toLowerCase();
  if (m == null || m.isEmpty) return null;
  for (final a in all) {
    if (a.name.trim().toLowerCase() == m) return a;
  }
  return null;
}

/// Names of [type] in the user's order. Until the defaults are materialised as rows (first sync not done yet),
/// the built-in ones that have no row are appended so the form is never empty.
List<String> orderedCategoryNames(List<Category> rows, String type) {
  final mine = [for (final c in rows) if (c.type == type) c];
  final names = [for (final c in mine) c.name];
  if (mine.any(isDefaultCategory)) return names;
  final have = {for (final n in names) n.toLowerCase()};
  return [...names, ...defaultCategoryNames(type).where((d) => !have.contains(d))];
}
