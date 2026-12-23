import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../json_safe.dart';
import '../../models/account_model.dart';
import 'secure_store.dart';
import 'finance_api.dart';

/// Accounts as last seen from the server. [asOf] is set only when they came from the cache (offline).
class AccountsResult {
  final List<Account> accounts;
  final DateTime? asOf;
  const AccountsResult(this.accounts, [this.asOf]);
  bool get offline => asOf != null;
}

const _kList = 'accounts_cache', _kAt = 'accounts_cache_at', _kLast = 'accounts_last_used';

/// Fetches accounts; on any failure falls back to the cached copy (empty if none).
Future<AccountsResult> loadAccounts(FinanceApi api) async {
  try {
    final list = [for (final j in await api.accounts()) Account.fromJson(j)];
    try {
      // Account names and balances are financial data: secure storage, not SharedPreferences.
      await secureStore.write(key: _kList, value: jsonEncode([for (final a in list) a.toJson()]));
      await secureStore.write(key: _kAt, value: DateTime.now().toIso8601String());
    } catch (_) {}
    return AccountsResult(list);
  } catch (_) {
    try {
      final raw = await secureStore.read(key: _kList);
      if (raw != null) {
        return AccountsResult(
          [for (final j in jList(jsonDecode(raw))) Account.fromJson(j)],
          DateTime.tryParse(await secureStore.read(key: _kAt) ?? '') ?? DateTime.now(),
        );
      }
    } catch (_) {}
    return AccountsResult(const [], DateTime.now());
  }
}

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
