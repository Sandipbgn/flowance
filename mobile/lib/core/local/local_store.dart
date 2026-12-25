import 'package:sqflite/sqflite.dart';
import '../sync/outbox.dart';
import 'db_provider.dart';
import 'entity_specs.dart';
import 'tx_history.dart';

/// The only way repositories write: the row change and its outbox entry share ONE transaction (principle 2).
/// For expenses and income the same transaction also appends a history entry ([TxHistory]); [source] and [batchId] tag it.
class LocalStore {
  final DBProvider dbProvider;
  LocalStore([DBProvider? provider]) : dbProvider = provider ?? DBProvider();

  Future<Database> get db => dbProvider.database;

  static Future<Row?> _row(DatabaseExecutor t, EntitySpec spec, String id) async =>
      (await t.query(spec.table, where: 'id = ?', whereArgs: [id])).firstOrNull;

  /// In-transaction building blocks (also used by revert). [action] overrides the logged action ('revert').
  static Future<void> createIn(DatabaseExecutor t, EntitySpec spec, Row row,
      {String source = 'manual', String? batchId, String action = 'create'}) async {
    final id = row['id'] as String;
    final before = tracksHistory(spec) ? await _row(t, spec, id) : null;
    await t.insert(spec.table, row, conflictAlgorithm: ConflictAlgorithm.replace);
    await Outbox.append(t, entity: spec.entity, id: id, op: 'create', payload: spec.toData(row));
    if (tracksHistory(spec)) {
      await TxHistory.log(t, spec, id, action, before: before, after: await _row(t, spec, id), source: source, batchId: batchId);
    }
  }

  static Future<bool> updateIn(DatabaseExecutor t, EntitySpec spec, String id, Row changes,
      {String source = 'manual', String? batchId, String action = 'update'}) async {
    final before = tracksHistory(spec) ? await _row(t, spec, id) : null;
    if (await t.update(spec.table, changes, where: 'id = ?', whereArgs: [id]) == 0) return false;
    final row = (await _row(t, spec, id))!;
    await Outbox.append(t, entity: spec.entity, id: id, op: 'update', payload: spec.toData(row));
    if (tracksHistory(spec)) await TxHistory.log(t, spec, id, action, before: before, after: row, source: source, batchId: batchId);
    return true;
  }

  static Future<bool> removeIn(DatabaseExecutor t, EntitySpec spec, String id,
      {String source = 'manual', String? batchId, String action = 'delete'}) async {
    final before = tracksHistory(spec) ? await _row(t, spec, id) : null;
    if (await t.delete(spec.table, where: 'id = ?', whereArgs: [id]) == 0) return false;
    await Outbox.append(t, entity: spec.entity, id: id, op: 'delete');
    if (tracksHistory(spec)) await TxHistory.log(t, spec, id, action, before: before, source: source, batchId: batchId);
    return true;
  }

  Future<void> _done(Database d, EntitySpec spec) async {
    if (tracksHistory(spec)) await TxHistory.prune(d);
    Outbox.notifyChanged();
  }

  Future<void> create(EntitySpec spec, Row row, {String source = 'manual', String? batchId}) async {
    final d = await db;
    await d.transaction((t) => createIn(t, spec, row, source: source, batchId: batchId));
    await _done(d, spec);
  }

  /// Applies [changes] to an existing row; false when the row does not exist (nothing is queued).
  Future<bool> update(EntitySpec spec, String id, Row changes, {String source = 'manual', String? batchId}) async {
    final d = await db;
    final ok = await d.transaction((t) => updateIn(t, spec, id, changes, source: source, batchId: batchId));
    if (ok) await _done(d, spec);
    return ok;
  }

  Future<bool> remove(EntitySpec spec, String id, {String source = 'manual', String? batchId}) async {
    final d = await db;
    final ok = await d.transaction((t) => removeIn(t, spec, id, source: source, batchId: batchId));
    if (ok) await _done(d, spec);
    return ok;
  }
}
