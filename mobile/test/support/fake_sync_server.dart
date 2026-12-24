import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flowance/core/json_safe.dart';
import 'package:flowance/core/services/secure_http.dart' show ApiException;
import 'package:flowance/core/sync/attachment_transport.dart';
import 'package:flowance/core/sync/transport.dart';

/// In-memory implementation of the /sync wire contract (OFFLINE_FIRST.md) used by the engine tests.
class FakeSyncServer implements SyncTransport, AttachmentTransport {
  int rev = 0;
  final rows = <String, ({int rev, Json data})>{}; // "entity/id"
  final tombstones = <String, int>{};
  final results = <String, Json>{}; // opId -> first result (for duplicates)
  final pushLog = <List<Json>>[];
  final pullLog = <int>[]; // `since` of each pull
  int maxPage = 500;
  int purgeHorizon = 0; // a client cursor in (0, purgeHorizon) gets resetRequired

  /// Return an error code to reject the op.
  String? Function(Json op)? rejectIf;

  /// Applies the next push fully, then fails the response (app killed / connection dropped after the server applied).
  bool loseNextPushResponse = false;
  Object? failNext; // thrown by the next call (any kind)
  Completer<void>? pushGate, pullGate;
  int inFlight = 0, maxInFlight = 0;

  // ---- attachments (binary half), additive ----
  final blobs = <String, Uint8List>{};
  final uploadLog = <String>[];
  int? failUploadStatus; // every upload answers this HTTP status (0 = network error) while set
  Object? failDownload;

  @override
  Future<void> upload(String id, Uint8List bytes, String sha256) async {
    uploadLog.add(id);
    final s = failUploadStatus;
    if (s != null) {
      if (s == 0) throw const SocketException('offline');
      throw ApiException(s, 'no');
    }
    if (!rows.containsKey(key('attachment', id))) throw ApiException(404, 'metadata not on server');
    blobs[id] = bytes;
  }

  @override
  Future<Uint8List> download(String id) async {
    final f = failDownload;
    if (f != null) throw f;
    return blobs[id] ?? (throw ApiException(404, 'no file'));
  }

  static String key(String e, String id) => '$e/$id';

  /// Test helper: another device writes directly.
  void put(String entity, String id, Json data) {
    rows[key(entity, id)] = (rev: ++rev, data: data);
    tombstones.remove(key(entity, id));
  }

  void remove(String entity, String id) {
    rows.remove(key(entity, id));
    tombstones[key(entity, id)] = ++rev;
  }

  Json _record(String id, Json data) =>
      {'id': id, ...data, 'createdAt': '2025-01-01T00:00:00.000Z', 'updatedAt': '2025-01-02T00:00:00.000Z'};

  Json _apply(Json op) {
    final opId = op['opId'] as String, entity = op['entity'] as String, id = op['id'] as String;
    if (results.containsKey(opId)) return {...results[opId]!, 'status': 'duplicate'};
    Json r;
    final reject = rejectIf?.call(op);
    final data = (op['data'] as Map?)?.cast<String, dynamic>();
    if (reject != null) {
      r = {'opId': opId, 'status': 'rejected', 'error': {'code': reject, 'message': 'no: $reject'}};
    } else if (op['op'] == 'upsert' &&
        data?['accountId'] != null &&
        !rows.containsKey(key('account', data!['accountId'] as String))) {
      r = {'opId': opId, 'status': 'rejected', 'error': {'code': 'UNKNOWN_ACCOUNT', 'message': 'unknown account'}};
    } else if (op['op'] == 'upsert' && tombstones.containsKey(key(entity, id))) {
      r = {'opId': opId, 'status': 'rejected', 'error': {'code': 'GONE', 'message': 'deleted elsewhere'}};
    } else if (op['op'] == 'upsert') {
      rows[key(entity, id)] = (rev: ++rev, data: data!);
      r = {'opId': opId, 'status': 'applied', 'rev': rev, 'record': _record(id, data)};
    } else {
      rows.remove(key(entity, id));
      tombstones[key(entity, id)] = ++rev;
      r = {'opId': opId, 'status': 'applied', 'rev': rev};
    }
    if (r['status'] == 'applied') results[opId] = r;
    return r;
  }

  Future<T> _track<T>(Future<T> Function() f) async {
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      return await f();
    } finally {
      inFlight--;
    }
  }

  @override
  Future<Json> push(List<Json> ops) => _track(() async {
        final f = failNext;
        if (f != null) {
          failNext = null;
          throw f;
        }
        pushLog.add(ops);
        await pushGate?.future;
        if (ops.length > 100) throw StateError('batch > 100');
        final res = [for (final o in ops) _apply(o)];
        if (loseNextPushResponse) {
          loseNextPushResponse = false;
          throw const SocketException('connection lost');
        }
        return {'rev': rev, 'results': res};
      });

  @override
  Future<Json> pull(int since, int limit) => _track(() async {
        final f = failNext;
        if (f != null) {
          failNext = null;
          throw f;
        }
        pullLog.add(since);
        await pullGate?.future;
        if (since > 0 && since < purgeHorizon) {
          return {'rev': rev, 'hasMore': false, 'resetRequired': true, 'changes': []};
        }
        final all = <Json>[
          for (final e in rows.entries)
            if (e.value.rev > since)
              {
                'entity': e.key.split('/').first,
                'id': e.key.split('/').last,
                'rev': e.value.rev,
                'deleted': false,
                'data': _record(e.key.split('/').last, e.value.data),
              },
          for (final e in tombstones.entries)
            if (e.value > since)
              {'entity': e.key.split('/').first, 'id': e.key.split('/').last, 'rev': e.value, 'deleted': true},
        ]..sort((a, b) => (a['rev'] as int).compareTo(b['rev'] as int));
        final n = limit < maxPage ? limit : maxPage;
        return {'rev': rev, 'hasMore': all.length > n, 'resetRequired': false, 'changes': all.take(n).toList()};
      });
}
