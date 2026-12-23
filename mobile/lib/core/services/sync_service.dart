import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:sqflite/sqflite.dart';
import '../local/db_provider.dart';
import '../json_safe.dart';
import 'api_client.dart';
import 'auth_service.dart';

/// Two-way sync between the local SQLite tables and the server.
///
/// Push: rows with `synced = 0` are sent (POST is an idempotent upsert because
/// the client supplies the UUID; deletes call DELETE then drop the local row).
/// Pull: server rows are inserted/updated unless the local copy has unsynced
/// edits (local edits win until pushed). Synced local rows missing on the
/// server were deleted elsewhere and are removed.
/// Covers expenses and budgets; saving goals stay local-only.
class SyncService {
  static final _log = Logger('SyncService');

  final ApiClient api;
  final AuthService auth;
  final DBProvider _db;
  final ValueNotifier<bool> isSyncing = ValueNotifier<bool>(false);
  final ValueNotifier<DateTime?> lastSynced = ValueNotifier<DateTime?>(null);
  String? lastError;

  SyncService({required this.api, required this.auth, DBProvider? db})
      : _db = db ?? DBProvider();

  /// Never throws; check [lastError] afterwards. Safe to call repeatedly.
  Future<void> sync() async {
    if (isSyncing.value || !auth.isAuthenticated) return;
    isSyncing.value = true;
    lastError = null;
    try {
      await _push('expenses', '/expenses', _expenseBody);
      await _push('budgets', '/budgets', _budgetBody);
      await _pull('expenses', '/expenses', _expenseRow);
      await _pull('budgets', '/budgets', _budgetRow);
      lastSynced.value = DateTime.now();
    } catch (e) {
      lastError = e is ApiException ? e.message : '$e';
      _log.warning('Sync failed: $lastError');
    } finally {
      isSyncing.value = false;
    }
  }

  /// Call on logout / account deletion so the next account never inherits (or
  /// pushes) this user's rows. Tries one last sync first unless [pushFirst] is false.
  /// Saving goals are local-only and deliberately kept.
  Future<void> clearLocalData({bool pushFirst = true}) async {
    if (pushFirst) await sync();
    final db = await _db.database;
    await db.delete('expenses');
    await db.delete('budgets');
    await db.delete('saving_goals'); // goals are local-only: the next user must not see them
    lastSynced.value = null;
  }

  // ---- row <-> JSON mapping ----

  Map<String, dynamic> _expenseBody(Map<String, Object?> r) => {
        'id': r['id'],
        'amount': r['amount'],
        'description': r['description'],
        'category': r['category'],
        'date': r['date'],
        if (r['tags'] != null) 'tags': r['tags'],
        if (r['paymentMethod'] != null) 'paymentMethod': r['paymentMethod'],
        if (r['note'] != null) 'note': r['note'],
        if (r['accountId'] != null) 'accountId': r['accountId'],
      };

  Map<String, dynamic> _budgetBody(Map<String, Object?> r) => {
        'id': r['id'],
        'amount': r['amount'],
        'category': r['category'],
        'month': r['month'],
        'year': r['year'],
      };

  Map<String, Object?>? _expenseRow(Map<String, dynamic> j) => {
        'id': jStr(j['id']),
        'amount': double.parse('${j['amount']}'),
        'description': jStr(j['description']),
        'category': jStr(j['category']),
        'date': '${j['date']}'.substring(0, 10),
        'tags': jStrOrNull(j['tags']),
        'paymentMethod': jStrOrNull(j['paymentMethod']),
        'note': jStrOrNull(j['note']),
        'accountId': jStrOrNull(j['accountId']),
        'createdAt': jStr(j['createdAt']),
        'updatedAt': jStr(j['updatedAt']),
      };

  /// Overall (category-less) budgets and custom-period budgets only exist
  /// server-side; the app's monthly per-category model can't hold them.
  Map<String, Object?>? _budgetRow(Map<String, dynamic> j) {
    if (j['category'] is! String) return null;
    final y = jInt(j['year']), m = jInt(j['month']);
    final lastDay = DateTime(y, m + 1, 0).day;
    final fullMonth = '${j['startDate']}'.startsWith('$y-${m.toString().padLeft(2, '0')}-01') &&
        '${j['endDate']}'.endsWith('-${lastDay.toString().padLeft(2, '0')}');
    if (!fullMonth) return null;
    return {
      'id': jStr(j['id']),
      'amount': double.parse('${j['amount']}'),
      'category': jStr(j['category']),
      'month': m,
      'year': y,
      'createdAt': jStr(j['createdAt']),
      'updatedAt': jStr(j['updatedAt']),
    };
  }

  // ---- generic push / pull ----

  Future<void> _push(String table, String path,
      Map<String, dynamic> Function(Map<String, Object?>) body) async {
    final db = await _db.database;
    final dirty = await db.query(table, where: 'synced = 0');
    for (final row in dirty) {
      final id = row['id'] as String;
      try {
        if (row['deleted'] == 1) {
          try {
            await api.delete('$path/$id');
          } on ApiException catch (e) {
            if (e.status != 404) rethrow; // already gone on the server
          }
          await db.delete(table, where: 'id = ?', whereArgs: [id]);
        } else {
          await api.post(path, body(row));
          await db.update(table, {'synced': 1}, where: 'id = ?', whereArgs: [id]);
        }
      } on ApiException catch (e) {
        if (e.status >= 500 || e.status == 401) rethrow;
        // 4xx: this row is invalid server-side (e.g. unknown category); skip it.
        _log.warning('Skipping $table/$id: ${e.message}');
        lastError = e.message;
      }
    }
  }

  Future<void> _pull(String table, String path,
      Map<String, Object?>? Function(Map<String, dynamic>) toRow) async {
    final db = await _db.database;
    final remote = jList(await api.get(path));
    final remoteIds = <String>{};
    final batch = db.batch();
    final local = {
      for (final r in await db.query(table)) r['id'] as String: r,
    };
    for (final j in remote) {
      Map<String, Object?>? row;
      try {
        row = toRow(j);
      } catch (_) {
        if (j['id'] is String) remoteIds.add(j['id'] as String); // keep our copy, do not treat it as deleted
        continue; // one malformed server row must not abort the whole sync
      }
      if (row == null) continue;
      final id = row['id'] as String;
      remoteIds.add(id);
      final mine = local[id];
      if (mine != null) {
        if (mine['synced'] == 0) continue; // unsynced local edit wins
        final newer = DateTime.parse('${row['updatedAt']}')
            .isAfter(DateTime.parse('${mine['updatedAt']}'));
        if (!newer) continue;
      }
      batch.insert(table, {...row, 'synced': 1, 'deleted': 0},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    for (final entry in local.entries) {
      final r = entry.value;
      if (r['synced'] == 1 && !remoteIds.contains(entry.key)) {
        batch.delete(table, where: 'id = ?', whereArgs: [entry.key]);
      }
    }
    await batch.commit(noResult: true);
  }
}
