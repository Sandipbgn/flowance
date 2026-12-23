import 'package:sqflite/sqflite.dart';
import '../sync/outbox.dart';
import 'db_provider.dart';
import 'entity_specs.dart';

/// The only way repositories write: the row change and its outbox entry share ONE transaction (principle 2).
class LocalStore {
  final DBProvider dbProvider;
  LocalStore([DBProvider? provider]) : dbProvider = provider ?? DBProvider();

  Future<Database> get db => dbProvider.database;

  Future<void> create(EntitySpec spec, Row row) async {
    final d = await db;
    await d.transaction((t) async {
      await t.insert(spec.table, row, conflictAlgorithm: ConflictAlgorithm.replace);
      await Outbox.append(t, entity: spec.entity, id: row['id'] as String, op: 'create', payload: spec.toData(row));
    });
    Outbox.notifyChanged();
  }

  /// Applies [changes] to an existing row; false when the row does not exist (nothing is queued).
  Future<bool> update(EntitySpec spec, String id, Row changes) async {
    final d = await db;
    final ok = await d.transaction((t) async {
      if (await t.update(spec.table, changes, where: 'id = ?', whereArgs: [id]) == 0) return false;
      final row = (await t.query(spec.table, where: 'id = ?', whereArgs: [id])).first;
      await Outbox.append(t, entity: spec.entity, id: id, op: 'update', payload: spec.toData(row));
      return true;
    });
    if (ok) Outbox.notifyChanged();
    return ok;
  }

  Future<bool> remove(EntitySpec spec, String id) async {
    final d = await db;
    final ok = await d.transaction((t) async {
      if (await t.delete(spec.table, where: 'id = ?', whereArgs: [id]) == 0) return false;
      await Outbox.append(t, entity: spec.entity, id: id, op: 'delete');
      return true;
    });
    if (ok) Outbox.notifyChanged();
    return ok;
  }
}
