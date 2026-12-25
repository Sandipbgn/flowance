import 'package:uuid/uuid.dart';
import '../local/db_provider.dart';
import '../repositories/expense_repository.dart';
import '../../models/expense_model.dart';
import 'entity_specs.dart';
import 'local_store.dart';

class LocalExpenseRepository implements ExpenseRepository {
  final DBProvider dbProvider;
  final LocalStore _store;
  final Uuid uuid = const Uuid();

  LocalExpenseRepository({DBProvider? provider})
      : dbProvider = provider ?? DBProvider(),
        _store = LocalStore(provider);

  static String _day(DateTime d) => d.toIso8601String().split('T').first;

  @override
  Future<Expense?> createExpense(Expense expense, {String source = 'manual', String? batchId}) async {
    final String id = expense.id.isNotEmpty ? expense.id : uuid.v4();
    final now = DateTime.now();
    await _store.create(specExpense, {
      'id': id,
      'amount': expense.amount,
      'description': expense.description,
      'category': expense.categoryKey,
      'date': _day(expense.date),
      'tags': expense.tags,
      'paymentMethod': expense.paymentMethod,
      'note': expense.note,
      'accountId': expense.accountId,
      'createdAt': expense.createdAt.toIso8601String(),
      'updatedAt': expense.updatedAt.toIso8601String(),
    }, source: source, batchId: batchId);
    return expense.copyWith(id: id, createdAt: expense.createdAt, updatedAt: now);
  }

  @override
  Future<bool> deleteExpense(String id, {String source = 'manual', String? batchId}) => _store.remove(specExpense, id, source: source, batchId: batchId);

  @override
  Future<Expense?> getExpenseById(String id) async {
    final db = await dbProvider.database;
    final results = await db.query('expenses', where: 'id = ?', whereArgs: [id]);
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
    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (category != null) {
      whereClauses.add('category = ?');
      whereArgs.add(category.toString().split('.').last);
    }
    if (startDate != null) {
      whereClauses.add('date >= ?');
      whereArgs.add(_day(startDate));
    }
    if (endDate != null) {
      whereClauses.add('date <= ?');
      whereArgs.add(_day(endDate));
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

    final results = await db.query('expenses',
        where: whereClauses.isEmpty ? null : whereClauses.join(' AND '), whereArgs: whereArgs, orderBy: 'date DESC');
    return results.map((m) => _fromMap(m)).toList();
  }

  @override
  Future<Expense?> updateExpense(Expense expense, {String source = 'manual', String? batchId}) async {
    final updated = expense.copyWith(updatedAt: DateTime.now());
    final ok = await _store.update(specExpense, updated.id, {
      'amount': updated.amount,
      'description': updated.description,
      'category': updated.categoryKey,
      'date': _day(updated.date),
      'tags': updated.tags,
      'paymentMethod': updated.paymentMethod,
      'note': updated.note,
      'accountId': updated.accountId,
      'updatedAt': updated.updatedAt.toIso8601String(),
    }, source: source, batchId: batchId);
    return ok ? updated : null;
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
