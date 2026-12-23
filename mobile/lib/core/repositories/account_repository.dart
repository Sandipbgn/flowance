import '../../models/account_model.dart';

abstract class AccountRepository {
  Future<Account> createAccount({required String name, AccountType type = AccountType.other, double openingBalance = 0});

  /// Balances are computed locally (opening + income − expenses + transfers in − out).
  Future<List<Account>> getAccounts();
  Future<Account?> getAccountById(String id);
  Future<Account?> updateAccount(String id, {String? name, AccountType? type, double? openingBalance, bool? archived});

  /// False when the account has transactions/transfers (archive it instead) or does not exist.
  Future<bool> deleteAccount(String id);
}
