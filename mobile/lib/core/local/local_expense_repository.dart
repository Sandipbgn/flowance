import 'package:uuid/uuid.dart';
import 'package:sqflite/sqflite.dart';
import '../local/db_provider.dart';
import '../repositories/expense_repository.dart';
import '../../models/expense_model.dart';

class LocalExpenseRepository implements ExpenseRepository {
  final DBProvider dbProvider;
  final Uuid uuid = const Uuid();

  LocalExpenseRepository({DBProvider? provider}) : dbProvider = provider ?? DBProvider();

  @override
  Future<Expense?> createExpense(Expense expense) async {
    final db = await dbProvider.database;
    final String id = expense.id.isNotEmpty ? expense.id : uuid.v4();
    final now = DateTime.now();
    final record = {
      'id': id,
      'amount': expense.amount,
      'description': expense.description,
      'category': expense.categoryKey,
      'date': expense.date.toIso8601String().split('T').first,
      'tags': expense.tags,
      'paymentMethod': expense.paymentMethod,
      'note': expense.note,
      'accountId': expense.accountId,
      'createdAt': expense.createdAt.toIso8601String(),
      'updatedAt': expense.updatedAt.toIso8601String(),
      'synced': 0,
      'deleted': 0,
    };

    await db.insert('expenses', record, conflictAlgorithm: ConflictAlgorithm.replace);

    return expense.copyWith(id: id, createdAt: expense.createdAt, updatedAt: now);
  }

  @override
  Future<bool> deleteExpense(String id) async {
    final db = await dbProvider.database;
    // Soft delete to maintain sync history
    final count = await db.update(
      'expenses',
      {'deleted': 1, 'synced': 0, 'updatedAt': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
    return count > 0;
  }

  @override
  Future<Expense?> getExpenseById(String id) async {
    final db = await dbProvider.database;
    final results = await db.query('expenses', where: 'id = ? AND deleted = 0', whereArgs: [id]);
    if (results.isEmpty) return null;
    return _fromMap(results.first);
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
    final db = await dbProvider.database;
    final whereClauses = <String>['deleted = 0'];
    final whereArgs = <dynamic>[];

    if (category != null) {
      whereClauses.add('category = ?');
      whereArgs.add(category.toString().split('.').last);
    }
    if (startDate != null) {
      whereClauses.add('date >= ?');
      whereArgs.add(startDate.toIso8601String().split('T').first);
    }
    if (endDate != null) {
      whereClauses.add('date <= ?');
      whereArgs.add(endDate.toIso8601String().split('T').first);
    }
    if (minAmount != null) {
      whereClauses.add('amount >= ?');
      whereArgs.add(minAmount);
    }
    if (maxAmount != null) {
      whereClauses.add('amount <= ?');
      whereArgs.add(maxAmount);
    }
    if (searchTerm != null && searchTerm.isNotEmpty) {
      whereClauses.add('(description LIKE ? OR tags LIKE ?)');
      final q = '%$searchTerm%';
      whereArgs.addAll([q, q]);
    }

    final whereString = whereClauses.join(' AND ');
    final results = await db.query('expenses', where: whereString, whereArgs: whereArgs, orderBy: 'date DESC');
    return results.map((m) => _fromMap(m)).toList();
  }

  @override
  Future<Expense?> updateExpense(Expense expense) async {
    final db = await dbProvider.database;
    final updated = expense.copyWith(updatedAt: DateTime.now());
    final record = {
      'amount': updated.amount,
      'description': updated.description,
      'category': updated.categoryKey,
      'date': updated.date.toIso8601String().split('T').first,
      'tags': updated.tags,
      'paymentMethod': updated.paymentMethod,
      'note': updated.note,
      'accountId': updated.accountId,
      'updatedAt': updated.updatedAt.toIso8601String(),
      'synced': 0,
      'deleted': 0,
    };
    final count = await db.update('expenses', record, where: 'id = ?', whereArgs: [updated.id]);
    return count > 0 ? updated : null;
  }

  Expense _fromMap(Map<String, Object?> map) {
    final (cat, custom) = Expense.parseCategory(map['category'] as String?);
    return Expense(
      id: map['id'] as String,
      amount: (map['amount'] as num).toDouble(),
      description: map['description'] as String,
      category: cat,
      customCategory: custom,
      date: DateTime.parse(map['date'] as String),
      tags: map['tags'] as String?,
      paymentMethod: map['paymentMethod'] as String?,
      note: map['note'] as String?,
      accountId: map['accountId'] as String?,
      createdAt: DateTime.parse(map['createdAt'] as String),
      updatedAt: DateTime.parse(map['updatedAt'] as String),
    );
  }
}
