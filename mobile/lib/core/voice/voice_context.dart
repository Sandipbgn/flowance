import '../../models/account_model.dart';
import '../../models/catalog_models.dart';
import '../../screens/add/add_form_logic.dart' show orderedCategoryNames;

/// The `context` part of `POST /voice/parse`: only what the server needs to choose from (the user's own category and
/// account names, their currency and today's date). No amounts, balances, ids or transaction history.
Map<String, dynamic> buildVoiceContext({
  required DateTime now,
  required String currency,
  required String uiLanguage,
  required List<Category> categories,
  required List<Account> accounts,
}) {
  List<String> names(Iterable<String> all) {
    final seen = <String>{};
    return [
      for (final n in all)
        if (n.trim().isNotEmpty && seen.add(n.trim().toLowerCase())) (n.trim().length > 60 ? n.trim().substring(0, 60) : n.trim())
    ].take(100).toList();
  }

  String p2(int n) => n.toString().padLeft(2, '0');
  return {
    'today': '${now.year}-${p2(now.month)}-${p2(now.day)}',
    'tzOffsetMinutes': now.timeZoneOffset.inMinutes,
    'currency': currency,
    'uiLanguage': uiLanguage,
    'categories': {
      'expense': names(orderedCategoryNames(categories, 'expense')),
      'income': names(orderedCategoryNames(categories, 'income')),
    },
    'accounts': names([for (final a in activeAccounts(accounts)) a.name]),
  };
}
