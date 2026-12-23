import '../../models/expense_model.dart';
import 'expense_repository.dart';
import '../local/local_expense_repository.dart';

class UnifiedExpenseRepository implements ExpenseRepository {
  final LocalExpenseRepository local;

  /// Local only; server sync is SyncService's job.
  UnifiedExpenseRepository({LocalExpenseRepository? localRepo}) : local = localRepo ?? LocalExpenseRepository();

  @override
  Future<Expense?> createExpense(Expense expense) async {
    return local.createExpense(expense);
  }

  @override
  Future<bool> deleteExpense(String id) async {
    return local.deleteExpense(id);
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
    return local.updateExpense(expense);
  }
}
