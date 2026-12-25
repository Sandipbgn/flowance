import 'package:uuid/uuid.dart';
import '../../models/income_model.dart';
import '../repositories/income_repository.dart';
import 'db_provider.dart';
import 'entity_specs.dart';
import 'local_store.dart';

class LocalIncomeRepository implements IncomeRepository {
  final DBProvider dbProvider;
  final LocalStore _store;
  LocalIncomeRepository({DBProvider? provider})
      : dbProvider = provider ?? DBProvider(),
        _store = LocalStore(provider);

  static String _day(DateTime d) => d.toIso8601String().split('T').first;

  Map<String, Object?> _cols(Income i) => {
        'amount': i.amount,
        'description': i.description,
        'category': i.category,
        'date': _day(i.date),
        'receivingMethod': i.receivingMethod,
        'note': i.note,
        'tags': i.tags,
        'accountId': i.accountId,
        'updatedAt': i.updatedAt.toIso8601String(),
      };

  @override
  Future<Income> createIncome(Income income, {String source = 'manual', String? batchId}) async {
    final now = DateTime.now();
    final id = income.id.isNotEmpty ? income.id : const Uuid().v4();
    final created = Income.fromJson({...income.toJson(), 'id': id, 'createdAt': now.toIso8601String(), 'updatedAt': now.toIso8601String()});
    await _store.create(specIncome, {'id': id, ..._cols(created), 'createdAt': now.toIso8601String()}, source: source, batchId: batchId);
    return created;
  }

  @override
  Future<List<Income>> getIncomes({DateTime? startDate, DateTime? endDate, String? searchTerm}) async {
    final db = await dbProvider.database;
    final w = <String>[], a = <Object?>[];
    if (startDate != null) {
      w.add('date >= ?');
      a.add(_day(startDate));
    }
    if (endDate != null) {
      w.add('date <= ?');
      a.add(_day(endDate));
    }
    if (searchTerm != null && searchTerm.isNotEmpty) {
      w.add('(description LIKE ? OR tags LIKE ?)');
      a.addAll(['%$searchTerm%', '%$searchTerm%']);
    }
    final rows = await db.query('income', where: w.isEmpty ? null : w.join(' AND '), whereArgs: a, orderBy: 'date DESC');
    return rows.map(Income.fromJson).toList();
  }

  @override
  Future<Income?> getIncomeById(String id) async {
    final rows = await (await dbProvider.database).query('income', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Income.fromJson(rows.first);
  }

  @override
  Future<Income?> updateIncome(Income income, {String source = 'manual', String? batchId}) async {
    final updated = Income.fromJson({...income.toJson(), 'updatedAt': DateTime.now().toIso8601String()});
    return await _store.update(specIncome, updated.id, _cols(updated), source: source, batchId: batchId) ? updated : null;
  }

  @override
  Future<bool> deleteIncome(String id, {String source = 'manual', String? batchId}) => _store.remove(specIncome, id, source: source, batchId: batchId);
}
