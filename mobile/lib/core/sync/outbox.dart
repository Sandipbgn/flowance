import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

/// One queued local change (D14). `op` is create | update | delete; the wire only knows upsert | delete.
class OutboxOp {
  final int seq;
  final String opId, entity, entityId, op, status, createdAt;
  final Map<String, dynamic>? payload;
  final int attempts;
  final String? errorCode, errorMessage;
  const OutboxOp({
    this.seq = 0,
    required this.opId,
    required this.entity,
    required this.entityId,
    required this.op,
    this.payload,
    this.attempts = 0,
    this.status = 'pending',
    this.errorCode,
    this.errorMessage,
    this.createdAt = '',
  });

  /// Possibly already applied by the server (sent at least once, outcome unknown): never edited afterwards.
  bool get frozen => status == 'pending' && attempts > 0;
  bool get failed => status == 'failed';

  factory OutboxOp.fromRow(Map<String, Object?> r) {
    String? code, msg;
    final le = r['lastError'] as String?;
    if (le != null) {
      try {
        final m = jsonDecode(le) as Map;
        code = m['code'] as String?;
        msg = m['message'] as String?;
      } catch (_) {
        msg = le;
      }
    }
    final p = r['payload'] as String?;
    return OutboxOp(
      seq: r['seq'] as int,
      opId: r['opId'] as String,
      entity: r['entity'] as String,
      entityId: r['entityId'] as String,
      op: r['op'] as String,
      payload: p == null ? null : Map<String, dynamic>.from(jsonDecode(p) as Map),
      attempts: r['attempts'] as int,
      status: r['status'] as String,
      errorCode: code,
      errorMessage: msg,
      createdAt: r['createdAt'] as String,
    );
  }

  Map<String, dynamic> toWire() => op == 'delete'
      ? {'opId': opId, 'entity': entity, 'op': 'delete', 'id': entityId}
      : {'opId': opId, 'entity': entity, 'op': 'upsert', 'id': entityId, 'data': payload};
}

enum CoalesceKind { append, mergeIntoPrev, dropPrevThenAppend, dropBoth }

class CoalesceResult {
  final CoalesceKind kind;
  const CoalesceResult(this.kind);
}

/// D14 coalescing, pure. [prev] is the latest queued op for the same row (or null), [next] the op kind being appended.
/// create+update → one create (payload of the update); create+delete → nothing; update+update → last;
/// update+delete → delete. A frozen [prev] (maybe already applied) is never touched.
CoalesceResult coalesce(OutboxOp? prev, String next) {
  if (prev == null || prev.frozen || prev.op == 'delete') return const CoalesceResult(CoalesceKind.append);
  if (prev.op == 'create') {
    if (next == 'update') return const CoalesceResult(CoalesceKind.mergeIntoPrev);
    if (next == 'delete') return const CoalesceResult(CoalesceKind.dropBoth);
    return const CoalesceResult(CoalesceKind.append);
  }
  // prev is an update
  if (next == 'update' || next == 'delete') return const CoalesceResult(CoalesceKind.dropPrevThenAppend);
  return const CoalesceResult(CoalesceKind.append);
}

/// Outbox table access. All writers take a [DatabaseExecutor] so they join the caller's transaction.
class Outbox {
  static const _uuid = Uuid();

  /// Bumped after every local write commits; the engine debounces a sync on it.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);
  static void notifyChanged() => changes.value++;

  static Future<void> append(DatabaseExecutor x,
      {required String entity, required String id, required String op, Map<String, dynamic>? payload}) async {
    final rows = await x.query('outbox',
        where: 'entity = ? AND entityId = ?', whereArgs: [entity, id], orderBy: 'seq DESC', limit: 1);
    final prev = rows.isEmpty ? null : OutboxOp.fromRow(rows.first);
    final payloadJson = payload == null ? null : jsonEncode(payload);
    switch (coalesce(prev, op).kind) {
      case CoalesceKind.mergeIntoPrev:
        await x.update('outbox', {'payload': payloadJson, 'status': 'pending', 'attempts': 0, 'lastError': null},
            where: 'seq = ?', whereArgs: [prev!.seq]);
        return;
      case CoalesceKind.dropBoth:
        await x.delete('outbox', where: 'seq = ?', whereArgs: [prev!.seq]);
        return;
      case CoalesceKind.dropPrevThenAppend:
        await x.delete('outbox', where: 'seq = ?', whereArgs: [prev!.seq]);
      case CoalesceKind.append:
        break;
    }
    await x.insert('outbox', {
      'opId': _uuid.v4(),
      'entity': entity,
      'entityId': id,
      'op': op,
      'payload': payloadJson,
      'attempts': 0,
      'status': 'pending',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    });
  }

  static Future<int> count(DatabaseExecutor x, String status) async =>
      Sqflite.firstIntValue(await x.rawQuery('SELECT COUNT(*) FROM outbox WHERE status = ?', [status])) ?? 0;

  /// Entity/id pairs that currently have any op (pending or failed): pull must not touch these rows.
  static Future<Set<String>> lockedKeys(DatabaseExecutor x) async =>
      {for (final r in await x.query('outbox', columns: ['entity', 'entityId'])) '${r['entity']}/${r['entityId']}'};
}
