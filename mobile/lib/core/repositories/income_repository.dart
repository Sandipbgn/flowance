import '../../models/income_model.dart';

abstract class IncomeRepository {
  Future<Income> createIncome(Income income);
  Future<List<Income>> getIncomes({DateTime? startDate, DateTime? endDate, String? searchTerm});
  Future<Income?> getIncomeById(String id);
  Future<Income?> updateIncome(Income income);
  Future<bool> deleteIncome(String id);
}
