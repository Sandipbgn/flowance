import 'package:flowance/core/repositories/account_repository.dart';
import 'package:flowance/core/repositories/catalog_repository.dart';
import 'package:flowance/core/repositories/expense_repository.dart';
import 'package:flowance/core/repositories/income_repository.dart';
import 'package:flowance/core/repositories/transfer_repository.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/models/catalog_models.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/models/income_model.dart';

/// In-memory repositories for widget tests (the real ones are covered with sqflite_ffi elsewhere).
class FakeExpenses implements ExpenseRepository {
  final List<Expense> items;
  final List<Expense> created = [];
  final List<String> deleted = [];
  FakeExpenses([List<Expense>? items]) : items = items ?? [];
  @override
  Future<List<Expense>> getExpenses({ExpenseCategory? category, DateTime? startDate, DateTime? endDate, double? minAmount, double? maxAmount, String? searchTerm}) async => List.of(items);
  @override
  Future<bool> deleteExpense(String id) async {
    deleted.add(id);
    return items.length != items.where((e) => e.id != id).length;
  }
  @override
  Future<Expense?> createExpense(Expense e) async {
    created.add(e);
    items.add(e);
    return e;
  }
  @override
  Future<Expense?> getExpenseById(String id) async => items.where((e) => e.id == id).firstOrNull;
  @override
  Future<Expense?> updateExpense(Expense e) async => e;
}

class FakeIncomes implements IncomeRepository {
  final List<Income> items;
  final List<Income> created = [];
  FakeIncomes([List<Income>? items]) : items = items ?? [];
  @override
  Future<Income> createIncome(Income i) async {
    created.add(i);
    items.add(i);
    return i;
  }
  @override
  Future<List<Income>> getIncomes({DateTime? startDate, DateTime? endDate, String? searchTerm}) async => List.of(items);
  @override
  Future<Income?> getIncomeById(String id) async => items.where((i) => i.id == id).firstOrNull;
  @override
  Future<Income?> updateIncome(Income i) async => i;
  @override
  Future<bool> deleteIncome(String id) async => items.remove(items.where((i) => i.id == id).firstOrNull);
}

class FakeTransfers implements TransferRepository {
  final List<Transfer> items = [];
  @override
  Future<Transfer> createTransfer({required String fromAccountId, required String toAccountId, required double amount, required DateTime date, String note = ''}) async {
    final t = Transfer(id: 't${items.length + 1}', fromAccountId: fromAccountId, toAccountId: toAccountId, amount: amount, date: date, note: note);
    items.add(t);
    return t;
  }
  @override
  Future<List<Transfer>> getTransfers({DateTime? from, DateTime? to, String? accountId}) async => List.of(items);
  @override
  Future<Transfer?> getTransferById(String id) async => items.where((t) => t.id == id).firstOrNull;
  @override
  Future<Transfer?> updateTransfer(Transfer t) async => t;
  @override
  Future<bool> deleteTransfer(String id) async => items.remove(items.where((t) => t.id == id).firstOrNull);
}

class FakeAccounts implements AccountRepository {
  final List<Account> items;
  FakeAccounts([List<Account>? items]) : items = items ?? [];
  @override
  Future<Account> createAccount({required String name, AccountType type = AccountType.other, double openingBalance = 0}) async {
    final a = Account(id: 'a${items.length + 1}', name: name, type: type, openingBalance: openingBalance, balance: openingBalance);
    items.add(a);
    return a;
  }
  @override
  Future<List<Account>> getAccounts() async => List.of(items);
  @override
  Future<Account?> getAccountById(String id) async => items.where((a) => a.id == id).firstOrNull;
  @override
  Future<Account?> updateAccount(String id, {String? name, AccountType? type, double? openingBalance, bool? archived}) async {
    final i = items.indexWhere((a) => a.id == id);
    if (i < 0) return null;
    final o = items[i];
    return items[i] = Account(id: id, name: name ?? o.name, type: type ?? o.type, openingBalance: openingBalance ?? o.openingBalance, balance: o.balance, archived: archived ?? o.archived);
  }
  @override
  Future<bool> deleteAccount(String id) async {
    items.removeWhere((a) => a.id == id);
    return true;
  }
}

class FakeCategories implements CategoryRepository {
  final List<Category> items;
  FakeCategories([List<String> names = const []])
      : items = [for (final n in names) Category(id: n, name: n, type: 'expense', createdAt: DateTime(2025))];
  @override
  Future<Category> createCategory(String name, String type) async {
    final c = Category(id: name, name: name.trim(), type: type, createdAt: DateTime.now());
    items.add(c);
    return c;
  }
  @override
  Future<List<Category>> getCategories({String? type}) async => [for (final c in items) if (type == null || c.type == type) c];
  @override
  Future<bool> deleteCategory(String id) async => true;
}

class FakePayments implements PaymentMethodRepository {
  final List<PaymentMethod> items;
  FakePayments([List<String> names = const []]) : items = [for (final n in names) PaymentMethod(id: n, name: n, createdAt: DateTime(2025))];
  @override
  Future<PaymentMethod> createPaymentMethod(String name) async {
    final m = PaymentMethod(id: name, name: name.trim(), createdAt: DateTime.now());
    items.add(m);
    return m;
  }
  @override
  Future<List<PaymentMethod>> getPaymentMethods() async => List.of(items);
  @override
  Future<bool> deletePaymentMethod(String id) async => true;
}
