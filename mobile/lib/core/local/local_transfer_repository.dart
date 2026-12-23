import 'package:uuid/uuid.dart';
import '../../models/account_model.dart';
import '../repositories/transfer_repository.dart';
import 'db_provider.dart';
import 'entity_specs.dart';
import 'local_store.dart';

class LocalTransferRepository implements TransferRepository {
  final DBProvider dbProvider;
  final LocalStore _store;
  LocalTransferRepository({DBProvider? provider})
      : dbProvider = provider ?? DBProvider(),
        _store = LocalStore(provider);

  static String _day(DateTime d) => d.toIso8601String().split('T').first;

  @override
  Future<Transfer> createTransfer({
    required String fromAccountId,
    required String toAccountId,
    required double amount,
    required DateTime date,
    String note = '',
  }) async {
    final id = const Uuid().v4();
    final now = DateTime.now().toIso8601String();
    await _store.create(specTransfer, {
      'id': id,
      'fromAccountId': fromAccountId,
      'toAccountId': toAccountId,
      'amount': amount,
      'date': _day(date),
      'note': note,
      'createdAt': now,
      'updatedAt': now,
    });
    return Transfer(id: id, fromAccountId: fromAccountId, toAccountId: toAccountId, amount: amount, date: date, note: note);
  }

  @override
  Future<List<Transfer>> getTransfers({DateTime? from, DateTime? to, String? accountId}) async {
    final db = await dbProvider.database;
    final w = <String>[], a = <Object?>[];
    if (from != null) {
      w.add('date >= ?');
      a.add(_day(from));
    }
    if (to != null) {
      w.add('date <= ?');
      a.add(_day(to));
    }
    if (accountId != null) {
      w.add('(fromAccountId = ? OR toAccountId = ?)');
      a.addAll([accountId, accountId]);
    }
    final rows = await db.query('transfers', where: w.isEmpty ? null : w.join(' AND '), whereArgs: a, orderBy: 'date DESC, createdAt DESC');
    return rows.map(Transfer.fromJson).toList();
  }

  @override
  Future<Transfer?> getTransferById(String id) async {
    final rows = await (await dbProvider.database).query('transfers', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Transfer.fromJson(rows.first);
  }

  @override
  Future<Transfer?> updateTransfer(Transfer t) async {
    final ok = await _store.update(specTransfer, t.id, {
      'fromAccountId': t.fromAccountId,
      'toAccountId': t.toAccountId,
      'amount': t.amount,
      'date': _day(t.date),
      'note': t.note,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    return ok ? t : null;
  }

  @override
  Future<bool> deleteTransfer(String id) => _store.remove(specTransfer, id);
}
