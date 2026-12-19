import 'package:flutter/foundation.dart';
import '../../models/expense_model.dart';
import 'expense_repository.dart';
import '../local/local_expense_repository.dart';
import '../remote/remote_expense_repository.dart';

class UnifiedExpenseRepository implements ExpenseRepository {
  final LocalExpenseRepository local;
  final RemoteExpenseRepository? remote;
  final ValueNotifier<bool> syncEnabled;

  UnifiedExpenseRepository({LocalExpenseRepository? localRepo, RemoteExpenseRepository? remoteRepo, ValueNotifier<bool>? sync})
      : local = localRepo ?? LocalExpenseRepository(),
        remote = remoteRepo,
        syncEnabled = sync ?? ValueNotifier<bool>(false);

  @override
  Future<Expense?> createExpense(Expense expense) async {
    final created = await local.createExpense(expense);
    // Optionally route to remote if sync is enabled (placeholder)
    if (syncEnabled.value && remote != null) {
      // Implement sync later
    }
    return created;
  }

  @override
  Future<bool> deleteExpense(String id) async {
    final deleted = await local.deleteExpense(id);
    if (deleted && syncEnabled.value && remote != null) {
      // Implement sync for deletes
    }
    return deleted;
  }

  @override
  Future<Expense?> getExpenseById(String id) async {
    return await local.getExpenseById(id);
  }

  @override
  Future<List<Expense>> getExpenses({
    ExpenseCategory? category,
    DateTime? startDate,
    DateTime? endDate,
    double? minAmount,
    double? maxAmount,
    String? searchTerm,
  }) async {
    return await local.getExpenses(
      category: category,
      startDate: startDate,
      endDate: endDate,
      minAmount: minAmount,
      maxAmount: maxAmount,
      searchTerm: searchTerm,
    );
  }

  @override
  Future<Expense?> updateExpense(Expense expense) async {
    final updated = await local.updateExpense(expense);
    if (updated != null && syncEnabled.value && remote != null) {
      // Implement remote sync later
    }
    return updated;
  }
}
