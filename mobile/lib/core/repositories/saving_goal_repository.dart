import '../../models/saving_goal_model.dart';

abstract class SavingGoalRepository {
  Future<SavingGoal?> createSavingGoal(SavingGoal goal);
  Future<List<SavingGoal>> getSavingGoals();
  Future<SavingGoal?> getSavingGoalById(String id);
  Future<SavingGoal?> updateSavingGoal(SavingGoal goal);
  Future<bool> deleteSavingGoal(String id);
  Future<SavingGoal?> contributeFunds(String id, double amount);
  Future<SavingGoal?> withdrawFunds(String id, double amount);
}
