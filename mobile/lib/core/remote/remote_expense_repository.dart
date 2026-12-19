import '../../models/expense_model.dart';
import '../repositories/expense_repository.dart';
import '../services/expense_service.dart';

class RemoteExpenseRepository implements ExpenseRepository {
  final ExpenseService service;
  RemoteExpenseRepository({ExpenseService? service}) : service = service ?? ExpenseService();

  @override
  Future<Expense?> createExpense(Expense expense) async {
    // The remote service expects a token and fields; for now, return null - sync will handle remote
    return null;
  }

  @override
  Future<bool> deleteExpense(String id) async {
    // The service requires token; not implemented here in the generic interface
    return false;
  }

  @override
  Future<Expense?> getExpenseById(String id) async {
    return null;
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
    // Remote fetching will be implemented using token and ExpenseService in the future
    return [];
  }

  @override
  Future<Expense?> updateExpense(Expense expense) async {
    return null;
  }
}
