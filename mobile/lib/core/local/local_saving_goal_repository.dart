import 'package:uuid/uuid.dart';
import 'package:sqflite/sqflite.dart';
import '../local/db_provider.dart';
import '../repositories/saving_goal_repository.dart';
import '../../models/saving_goal_model.dart';

class LocalSavingGoalRepository implements SavingGoalRepository {
  final DBProvider dbProvider;
  final Uuid uuid = const Uuid();

  LocalSavingGoalRepository({DBProvider? provider}) : dbProvider = provider ?? DBProvider();

  @override
  Future<SavingGoal?> createSavingGoal(SavingGoal goal) async {
    final db = await dbProvider.database;
    final id = goal.id.isNotEmpty ? goal.id : uuid.v4();
    final now = DateTime.now();
    final record = {
      'id': id,
      'name': goal.name,
      'targetAmount': goal.targetAmount,
      'currentAmount': goal.currentAmount,
      'targetDate': goal.targetDate.toIso8601String(),
      'description': goal.description,
      'iconName': goal.iconName,
      'createdAt': now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
      'synced': 0,
      'deleted': 0,
    };
    await db.insert('saving_goals', record, conflictAlgorithm: ConflictAlgorithm.replace);
    return goal.copyWith(id: id, createdAt: now, updatedAt: now);
  }

  @override
  Future<bool> deleteSavingGoal(String id) async {
    final db = await dbProvider.database;
    final count = await db.update('saving_goals', {'deleted': 1, 'synced': 0, 'updatedAt': DateTime.now().toIso8601String()}, where: 'id = ?', whereArgs: [id]);
    return count > 0;
  }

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
    final results = await db.query('saving_goals', where: 'id = ? AND deleted = 0', whereArgs: [id]);
    if (results.isEmpty) return null;
    return _fromMap(results.first);
  }

  @override
  Future<List<SavingGoal>> getSavingGoals() async {
    final db = await dbProvider.database;
    final results = await db.query('saving_goals', where: 'deleted = 0', orderBy: 'targetDate ASC');
    return results.map((r) => _fromMap(r)).toList();
  }

  @override
  Future<SavingGoal?> updateSavingGoal(SavingGoal goal) async {
    final db = await dbProvider.database;
    final updated = goal.copyWith(updatedAt: DateTime.now());
    final record = {
      'name': updated.name,
      'targetAmount': updated.targetAmount,
      'currentAmount': updated.currentAmount,
      'targetDate': updated.targetDate.toIso8601String(),
      'description': updated.description,
      'iconName': updated.iconName,
      'updatedAt': updated.updatedAt.toIso8601String(),
      'synced': 0,
      'deleted': 0,
    };
    final count = await db.update('saving_goals', record, where: 'id = ?', whereArgs: [updated.id]);
    return count > 0 ? updated : null;
  }

  @override
  Future<SavingGoal?> contributeFunds(String id, double amount) async {
    if (amount <= 0) return null;
    final db = await dbProvider.database;
    final current = await getSavingGoalById(id);
    if (current == null) return null;
    final updated = current.copyWith(currentAmount: current.currentAmount + amount, updatedAt: DateTime.now());
    await updateSavingGoal(updated);
    return updated;
  }

  @override
  Future<SavingGoal?> withdrawFunds(String id, double amount) async {
    if (amount <= 0) return null;
    final db = await dbProvider.database;
    final current = await getSavingGoalById(id);
    if (current == null) return null;
    final updated = current.copyWith(currentAmount: current.currentAmount - amount, updatedAt: DateTime.now());
    await updateSavingGoal(updated);
    return updated;
  }
}
