import 'package:uuid/uuid.dart';
import 'entity_specs.dart';
import 'local_store.dart';
import '../local/db_provider.dart';
import '../repositories/saving_goal_repository.dart';
import '../../models/saving_goal_model.dart';

class LocalSavingGoalRepository implements SavingGoalRepository {
  final DBProvider dbProvider;
  final LocalStore _store;
  final Uuid uuid = const Uuid();

  LocalSavingGoalRepository({DBProvider? provider})
      : dbProvider = provider ?? DBProvider(),
        _store = LocalStore(provider);

  @override
  Future<SavingGoal?> createSavingGoal(SavingGoal goal) async {
    final id = goal.id.isNotEmpty ? goal.id : uuid.v4();
    final now = DateTime.now();
    await _store.create(specGoal, {
      'id': id,
      'name': goal.name,
      'targetAmount': goal.targetAmount,
      'currentAmount': goal.currentAmount,
      'targetDate': goal.targetDate.toIso8601String(),
      'description': goal.description,
      'iconName': goal.iconName,
      'createdAt': now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
    });
    return goal.copyWith(id: id, createdAt: now, updatedAt: now);
  }

  @override
  Future<bool> deleteSavingGoal(String id) => _store.remove(specGoal, id);

  SavingGoal _fromMap(Map<String, Object?> map) {
    return SavingGoal(
      id: map['id'] as String,
      name: map['name'] as String,
      targetAmount: (map['targetAmount'] as num).toDouble(),
      currentAmount: (map['currentAmount'] as num).toDouble(),
      targetDate: DateTime.parse(map['targetDate'] as String),
      description: map['description'] as String?,
      iconName: map['iconName'] as String?,
      createdAt: DateTime.parse(map['createdAt'] as String),
      updatedAt: DateTime.parse(map['updatedAt'] as String),
    );
  }

  @override
  Future<SavingGoal?> getSavingGoalById(String id) async {
    final db = await dbProvider.database;
    final results = await db.query('saving_goals', where: 'id = ?', whereArgs: [id]);
    if (results.isEmpty) return null;
    return _fromMap(results.first);
  }

  @override
  Future<List<SavingGoal>> getSavingGoals() async {
    final db = await dbProvider.database;
    final results = await db.query('saving_goals', orderBy: 'targetDate ASC');
    return results.map((r) => _fromMap(r)).toList();
  }

  @override
  Future<SavingGoal?> updateSavingGoal(SavingGoal goal) async {
    final updated = goal.copyWith(updatedAt: DateTime.now());
    final ok = await _store.update(specGoal, updated.id, {
      'name': updated.name,
      'targetAmount': updated.targetAmount,
      'currentAmount': updated.currentAmount,
      'targetDate': updated.targetDate.toIso8601String(),
      'description': updated.description,
      'iconName': updated.iconName,
      'updatedAt': updated.updatedAt.toIso8601String(),
    });
    return ok ? updated : null;
  }

  @override
  Future<SavingGoal?> contributeFunds(String id, double amount) async {
    if (amount <= 0) return null;
    final current = await getSavingGoalById(id);
    if (current == null) return null;
    final updated = current.copyWith(currentAmount: current.currentAmount + amount, updatedAt: DateTime.now());
    await updateSavingGoal(updated);
    return updated;
  }

  @override
  Future<SavingGoal?> withdrawFunds(String id, double amount) async {
    if (amount <= 0) return null;
    final current = await getSavingGoalById(id);
    if (current == null || amount > current.currentAmount) return null;
    final updated = current.copyWith(currentAmount: current.currentAmount - amount, updatedAt: DateTime.now());
    await updateSavingGoal(updated);
    return updated;
  }
}
