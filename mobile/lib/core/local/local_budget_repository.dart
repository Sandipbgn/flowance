import 'package:uuid/uuid.dart';
import 'package:sqflite/sqflite.dart';
import '../local/db_provider.dart';
import '../repositories/budget_repository.dart';
import '../../models/budget_model.dart';
import '../../models/expense_model.dart';

class LocalBudgetRepository implements BudgetRepository {
  final DBProvider dbProvider;
  final Uuid uuid = const Uuid();

  LocalBudgetRepository({DBProvider? provider}) : dbProvider = provider ?? DBProvider();

  @override
  Future<Budget?> createBudget(Budget budget) async {
    final db = await dbProvider.database;
    final id = budget.id.isNotEmpty ? budget.id : uuid.v4();
    final now = DateTime.now();
    final record = {
      'id': id,
      'amount': budget.amount,
      'category': budget.category.toString().split('.').last,
      'month': budget.month,
      'year': budget.year,
      'createdAt': now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
      'synced': 0,
      'deleted': 0,
    };

    await db.insert('budgets', record, conflictAlgorithm: ConflictAlgorithm.replace);
    return budget.copyWith(id: id, createdAt: now, updatedAt: now);
  }

  @override
  Future<bool> deleteBudget(String id) async {
    final db = await dbProvider.database;
    final count = await db.update('budgets', {'deleted': 1, 'synced': 0, 'updatedAt': DateTime.now().toIso8601String()}, where: 'id = ?', whereArgs: [id]);
    return count > 0;
  }

  @override
  Future<Budget?> getBudgetById(String id) async {
    final db = await dbProvider.database;
    final results = await db.query('budgets', where: 'id = ? AND deleted = 0', whereArgs: [id]);
    if (results.isEmpty) return null;
    final map = results.first;
    return Budget(
      id: map['id'] as String,
      amount: (map['amount'] as num).toDouble(),
      category: ExpenseCategory.values.firstWhere((e) => e.toString().split('.').last == (map['category'] as String), orElse: () => ExpenseCategory.other),
      month: map['month'] as int,
      year: map['year'] as int,
      createdAt: DateTime.parse(map['createdAt'] as String),
      updatedAt: DateTime.parse(map['updatedAt'] as String),
    );
  }

  @override
  Future<List<Budget>> getBudgets({ExpenseCategory? category, int? month, int? year}) async {
    final db = await dbProvider.database;
    final whereClauses = <String>['deleted = 0'];
    final whereArgs = <dynamic>[];
    if (category != null) {
      whereClauses.add('category = ?');
      whereArgs.add(category.toString().split('.').last);
    }
    if (month != null) {
      whereClauses.add('month = ?');
      whereArgs.add(month);
    }
    if (year != null) {
      whereClauses.add('year = ?');
      whereArgs.add(year);
    }
    final where = whereClauses.join(' AND ');
    final results = await db.query('budgets', where: where, whereArgs: whereArgs);
    return results.map((map) => Budget(
      id: map['id'] as String,
      amount: (map['amount'] as num).toDouble(),
      category: ExpenseCategory.values.firstWhere((e) => e.toString().split('.').last == (map['category'] as String), orElse: () => ExpenseCategory.other),
      month: map['month'] as int,
      year: map['year'] as int,
      createdAt: DateTime.parse(map['createdAt'] as String),
      updatedAt: DateTime.parse(map['updatedAt'] as String),
    )).toList();
  }

  @override
  Future<Budget?> updateBudget(Budget budget) async {
    final db = await dbProvider.database;
    final updated = budget.copyWith(updatedAt: DateTime.now());
    final record = {
      'amount': updated.amount,
      'category': updated.category.toString().split('.').last,
      'month': updated.month,
      'year': updated.year,
      'updatedAt': updated.updatedAt.toIso8601String(),
      'synced': 0,
      'deleted': 0,
    };
    final count = await db.update('budgets', record, where: 'id = ?', whereArgs: [updated.id]);
    return count > 0 ? updated : null;
  }
}
