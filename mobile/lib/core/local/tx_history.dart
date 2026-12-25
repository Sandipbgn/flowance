import 'dart:convert';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../sync/outbox.dart';
import 'entity_specs.dart';
import 'local_store.dart';

const kHistoryDays = 180;
const kHistoryMaxRows = 5000;

/// Only expenses and income are logged (transfers, accounts, budgets, goals are not "transactions").
bool tracksHistory(EntitySpec s) => s == specExpense || s == specIncome;

/// DDL (schema v10). Local only: never synced, wiped with the database on logout.
Future<void> createTxHistoryTable(DatabaseExecutor db) async {
  await db.execute('CREATE TABLE IF NOT EXISTS tx_history (id INTEGER PRIMARY KEY AUTOINCREMENT, txId TEXT NOT NULL, '
      'entity TEXT NOT NULL, at TEXT NOT NULL, action TEXT NOT NULL, source TEXT NOT NULL, before TEXT, after TEXT, '
      'batchId TEXT, revertedBy INTEGER)');
  await db.execute('CREATE INDEX IF NOT EXISTS tx_history_tx ON tx_history (txId)');
  await db.execute('CREATE INDEX IF NOT EXISTS tx_history_batch ON tx_history (batchId)');
}

class HistoryEntry {
  final int id;
  final String txId, entity, action, source;
  final DateTime at;
  final Row? before, after;
  final String? batchId;
  final int? revertedBy;
  const HistoryEntry(this.id, this.txId, this.entity, this.at, this.action, this.source, this.before, this.after, this.batchId, this.revertedBy);

  factory HistoryEntry.fromRow(Row r) {
    Row? j(Object? s) => s == null ? null : Map<String, Object?>.from(jsonDecode(s as String) as Map);
    return HistoryEntry(r['id'] as int, r['txId'] as String, r['entity'] as String, DateTime.parse(r['at'] as String), r['action'] as String,
        r['source'] as String, j(r['before']), j(r['after']), r['batchId'] as String?, r['revertedBy'] as int?);
  }

  /// The row this entry is about, as it looked after (or, for a delete, before) the change.
  Row? get shown => after ?? before;
  bool get canRevert => revertedBy == null && action != 'revert';
}

class RevertResult {
  final int reverted;

  /// True when nothing was changed because later edits exist and [confirmed] was false.
  final bool needsConfirm;
  const RevertResult(this.reverted, {this.needsConfirm = false});
}

class TxHistory {
  /// Appends one entry. Call inside the same transaction as the change it describes.
  static Future<int> log(DatabaseExecutor x, EntitySpec spec, String id, String action,
      {Row? before, Row? after, String source = 'manual', String? batchId, DateTime? now}) async {
    return x.insert('tx_history', {
      'txId': id,
      'entity': spec.entity,
      'at': (now ?? DateTime.now()).toIso8601String(),
      'action': action,
      'source': source,
      'before': before == null ? null : jsonEncode(before),
      'after': after == null ? null : jsonEncode(after),
      'batchId': batchId,
    });
  }

  /// Newest first.
  static Future<List<HistoryEntry>> list(Database db, {String? txId, int limit = 300}) async => [
        for (final r in await db.query('tx_history',
            where: txId == null ? null : 'txId = ?', whereArgs: txId == null ? null : [txId], orderBy: 'id DESC', limit: limit))
          HistoryEntry.fromRow(r)
      ];

  /// Drops entries older than [kHistoryDays] and anything beyond the newest [kHistoryMaxRows].
  static Future<void> prune(DatabaseExecutor x, {DateTime? now, int maxRows = kHistoryMaxRows}) async {
    final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: kHistoryDays)).toIso8601String();
    await x.delete('tx_history', where: 'at < ?', whereArgs: [cutoff]);
    await x.delete('tx_history', where: 'id <= (SELECT id FROM tx_history ORDER BY id DESC LIMIT 1 OFFSET ?)', whereArgs: [maxRows]);
  }

  static EntitySpec _spec(String entity) => entity == 'income' ? specIncome : specExpense;

  /// Undoes one entry ([entryId]) or every open entry of a batch ([batchId]) through the normal write path (row + outbox +
  /// history in ONE transaction). If a transaction changed again after its entry, nothing is touched unless [confirmed].
  static Future<RevertResult> revert(Database db, {int? entryId, String? batchId, bool confirmed = false}) async {
    assert((entryId == null) != (batchId == null));
    final result = await db.transaction((t) async {
      final rows = await t.query('tx_history',
          where: entryId != null ? 'id = ?' : "batchId = ? AND revertedBy IS NULL AND action != 'revert'",
          whereArgs: [entryId ?? batchId],
          orderBy: 'id DESC');
      final entries = [for (final r in rows) HistoryEntry.fromRow(r)].where((e) => e.canRevert).toList();
      final current = <int, Row?>{};
      var later = false;
      for (final e in entries) {
        final cur = (await t.query(_spec(e.entity).table, where: 'id = ?', whereArgs: [e.txId])).firstOrNull;
        current[e.id] = cur;
        if (!_same(cur, e.after)) later = true;
      }
      if (later && !confirmed) return const RevertResult(0, needsConfirm: true);
      final revBatch = entries.length > 1 || batchId != null ? const Uuid().v4() : null;
      for (final e in entries) {
        final spec = _spec(e.entity);
        final cur = current[e.id];
        final target = e.before;
        final now = DateTime.now();
        if (target == null && cur == null) {
          await log(t, spec, e.txId, 'revert', source: 'manual', batchId: revBatch);
        } else if (target == null) {
          await LocalStore.removeIn(t, spec, e.txId, action: 'revert', batchId: revBatch);
        } else if (cur == null) {
          await LocalStore.createIn(t, spec, {...target, 'updatedAt': now.toIso8601String()}, action: 'revert', batchId: revBatch);
        } else {
          await LocalStore.updateIn(t, spec, e.txId, {...target, 'updatedAt': now.toIso8601String()}..remove('id'), action: 'revert', batchId: revBatch);
        }
        final newId = Sqflite.firstIntValue(await t.rawQuery('SELECT MAX(id) FROM tx_history'));
        await t.update('tx_history', {'revertedBy': newId}, where: 'id = ?', whereArgs: [e.id]);
      }
      return RevertResult(entries.length);
    });
    if (result.reverted > 0) {
      await prune(db);
      Outbox.notifyChanged();
    }
    return result;
  }

  static bool _same(Row? a, Row? b) {
    if (a == null || b == null) return a == b;
    return mapEquals(a, b);
  }
}
