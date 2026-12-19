import '../../models/budget_model.dart';
import '../../models/expense_model.dart';

abstract class BudgetRepository {
  Future<Budget?> createBudget(Budget budget);
  Future<List<Budget>> getBudgets({
    ExpenseCategory? category,
    int? month,
    int? year,
  });
  Future<Budget?> getBudgetById(String id);
  Future<Budget?> updateBudget(Budget budget);
  Future<bool> deleteBudget(String id);
}
