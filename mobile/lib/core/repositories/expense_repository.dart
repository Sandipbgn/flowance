import '../../models/expense_model.dart';

abstract class ExpenseRepository {
  Future<Expense?> createExpense(Expense expense, {String source = 'manual', String? batchId});
  Future<List<Expense>> getExpenses({
    ExpenseCategory? category,
    DateTime? startDate,
    DateTime? endDate,
    double? minAmount,
    double? maxAmount,
    String? searchTerm,
  });
  Future<Expense?> getExpenseById(String id);
  Future<Expense?> updateExpense(Expense expense, {String source = 'manual', String? batchId});
  Future<bool> deleteExpense(String id, {String source = 'manual', String? batchId});
}
