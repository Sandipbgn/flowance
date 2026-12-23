import 'package:shared_preferences/shared_preferences.dart';

const _kLast = 'accounts_last_used';

/// The account preselected on the next Expense/Income (device-local preference, not synced).
Future<String?> lastUsedAccountId() async {
  try {
    return (await SharedPreferences.getInstance()).getString(_kLast);
  } catch (_) {
    return null;
  }
}

Future<void> setLastUsedAccountId(String? id) async {
  try {
    final p = await SharedPreferences.getInstance();
    id == null ? await p.remove(_kLast) : await p.setString(_kLast, id);
  } catch (_) {}
}
