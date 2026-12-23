import 'package:uuid/uuid.dart';
import 'entity_specs.dart';
import 'local_store.dart';
import '../local/db_provider.dart';
import '../repositories/budget_repository.dart';
import '../../models/budget_model.dart';
import '../../models/expense_model.dart';

class LocalBudgetRepository implements BudgetRepository {
  final DBProvider dbProvider;
  final LocalStore _store;
  final Uuid uuid = const Uuid();

  LocalBudgetRepository({DBProvider? provider})
      : dbProvider = provider ?? DBProvider(),
        _store = LocalStore(provider);

  static Budget _fromRow(Map<String, Object?> map) {
    final (cat, custom) = Expense.parseCategory(map['category'] as String?);
    return Budget(
      id: map['id'] as String,
      amount: (map['amount'] as num).toDouble(),
      category: cat,
      customCategory: custom,
      month: map['month'] as int,
      year: map['year'] as int,
      createdAt: DateTime.parse(map['createdAt'] as String),
      updatedAt: DateTime.parse(map['updatedAt'] as String),
    );
  }

  @override
  Future<Budget?> createBudget(Budget budget) async {
    final id = budget.id.isNotEmpty ? budget.id : uuid.v4();
    final now = DateTime.now();
    await _store.create(specBudget, {
      'id': id,
      'amount': budget.amount,
      'category': budget.categoryKey,
      'month': budget.month,
      'year': budget.year,
      'createdAt': now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
    });
    return budget.copyWith(id: id, createdAt: now, updatedAt: now);
  }

  @override
  Future<bool> deleteBudget(String id) => _store.remove(specBudget, id);

  @override
  Future<Budget?> getBudgetById(String id) async {
    final db = await dbProvider.database;
    final results = await db.query('budgets', where: 'id = ?', whereArgs: [id]);
    if (results.isEmpty) return null;
    final map = results.first;
    return _fromRow(map);
  }

  @override
  Future<List<Budget>> getBudgets({ExpenseCategory? category, int? month, int? year}) async {
    final db = await dbProvider.database;
    final whereClauses = <String>[];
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
    final where = whereClauses.isEmpty ? null : whereClauses.join(' AND ');
    final results = await db.query('budgets', where: where, whereArgs: whereArgs);
    return results.map(_fromRow).toList();
  }

  @override
  Future<Budget?> updateBudget(Budget budget) async {
    final updated = budget.copyWith(updatedAt: DateTime.now());
    final ok = await _store.update(specBudget, updated.id, {
      'amount': updated.amount,
      'category': updated.categoryKey,
      'month': updated.month,
      'year': updated.year,
      'updatedAt': updated.updatedAt.toIso8601String(),
    });
    return ok ? updated : null;
  }
}
