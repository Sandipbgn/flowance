import '../../models/income_model.dart';

abstract class IncomeRepository {
  Future<Income> createIncome(Income income, {String source = 'manual', String? batchId});
  Future<List<Income>> getIncomes({DateTime? startDate, DateTime? endDate, String? searchTerm});
  Future<Income?> getIncomeById(String id);
  Future<Income?> updateIncome(Income income, {String source = 'manual', String? batchId});
  Future<bool> deleteIncome(String id, {String source = 'manual', String? batchId});
}
