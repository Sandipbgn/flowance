import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'dart:math';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:sqflite/sqflite.dart';
import '../json_safe.dart';
import '../local/currency_conversion.dart' show clearCurrencySnapshot;
import '../local/db_provider.dart';
import '../local/entity_specs.dart';
import '../local/local_attachment_repository.dart';
import '../services/secure_http.dart' show ApiException;
import 'attachment_transport.dart';
import 'connectivity.dart';
import 'outbox.dart';
import 'transport.dart';

enum SyncState { idle, syncing, offline, paused }

@immutable
class SyncStatus {
  final SyncState state;
  final int pending, failed;

  /// Photos waiting to be uploaded (their bytes are on this phone only).
  final int pendingUploads;
  final DateTime? lastSyncedAt;

  /// False until the first complete pull (or after resetRequired): local data is not complete yet.
  final bool initialSyncDone;
  const SyncStatus(
      {this.state = SyncState.idle, this.pending = 0, this.failed = 0, this.pendingUploads = 0, this.lastSyncedAt, this.initialSyncDone = false});

  /// True while the first full pull is running: show the one-time "Setting up your data" screen.
  bool get initialSyncing => !initialSyncDone && state == SyncState.syncing;

  @override
  bool operator ==(Object other) =>
      other is SyncStatus &&
      other.state == state &&
      other.pending == pending &&
      other.failed == failed &&
      other.pendingUploads == pendingUploads &&
      other.lastSyncedAt == lastSyncedAt &&
      other.initialSyncDone == initialSyncDone;
  @override
  int get hashCode => Object.hash(state, pending, failed, pendingUploads, lastSyncedAt, initialSyncDone);
}

/// Exponential backoff with jitter (±25 %), honouring `Retry-After` when it is longer.
Duration backoffDelay(int failures,
    {Duration base = const Duration(seconds: 5),
    Duration max = const Duration(minutes: 15),
    Duration? retryAfter,
    double random = 0.5}) {
  final exp = min(max.inMilliseconds.toDouble(), base.inMilliseconds * pow(2, failures < 1 ? 0 : failures - 1).toDouble());
  final d = Duration(milliseconds: (exp * (0.75 + 0.5 * random)).round());
  return retryAfter != null && retryAfter > d ? retryAfter : d;
}

class _Aborted implements Exception {}

class _BadResponse implements Exception {
  final String what;
  _BadResponse(this.what);
  @override
  String toString() => 'Bad sync response: $what';
}

/// Push the outbox, then pull changes (D9–D14). Single-flight, safe to kill at any moment, never throws from
/// its public entry points. See docs/decisions/phase3-mobile-data.md.
class SyncEngine with WidgetsBindingObserver {
  static final _log = Logger('SyncEngine');

  final DBProvider db;
  final SyncTransport transport;
  final bool Function() isAuthenticated;
  final ConnectivityHint? connectivity;
  final Duration debounce, periodic, backoffBase, backoffMax;
  final int batchSize, pageSize;
  final Random _random;
  final bool observeLifecycle;

  final ValueNotifier<SyncStatus> status = ValueNotifier(const SyncStatus());

  /// Bumped whenever sync wrote into the local tables (pull page / push result): UI can re-query.
  final ValueNotifier<int> dataVersion = ValueNotifier(0);

  SyncEngine({
    required this.db,
    required this.transport,
    required this.isAuthenticated,
    this.connectivity,
    this.debounce = const Duration(seconds: 2),
    this.periodic = const Duration(minutes: 15),
    this.backoffBase = const Duration(seconds: 5),
    this.backoffMax = const Duration(minutes: 15),
    this.batchSize = 100,
    this.pageSize = 500,
    this.observeLifecycle = true,
    Random? random,
  }) : _random = random ?? Random();

  /// Photo bytes go through the same transport object when it can carry them (ApiSyncTransport and the test fake do).
  AttachmentTransport? get blobs => transport is AttachmentTransport ? transport as AttachmentTransport : null;
  late final LocalAttachmentRepository attachments = LocalAttachmentRepository(provider: db);

  int _gen = 0;
  Future<void>? _running;
  bool _rerun = false, _started = false;
  Timer? _debounceT, _periodicT, _retryT;
  StreamSubscription<bool>? _connSub;
  DateTime? _backoffUntil;
  int _failures = 0;
  DateTime? _lastSyncedAt;

  // ---- lifecycle ----

  void start() {
    if (_started) return;
    _started = true;
    _gen++;
    Outbox.changes.addListener(_onLocalWrite);
    _connSub = connectivity?.onlineChanges.listen((online) {
      if (online) {
        _clearBackoff();
        _kick();
      }
    });
    if (observeLifecycle) {
      try {
        WidgetsBinding.instance.addObserver(this);
      } catch (_) {}
    }
    _startPeriodic();
    unawaited(_refresh());
    _kick();
  }

  /// Logout / session end: aborts any run in flight (it will not write again), cancels every timer.
  void stop() {
    _started = false;
    _gen++;
    Outbox.changes.removeListener(_onLocalWrite);
    _connSub?.cancel();
    _connSub = null;
    _debounceT?.cancel();
    _periodicT?.cancel();
    _retryT?.cancel();
    _backoffUntil = null;
    _failures = 0;
    _rerun = false;
    if (observeLifecycle) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
    }
    status.value = const SyncStatus();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _clearBackoff();
      _startPeriodic();
      _kick();
    } else if (state == AppLifecycleState.paused) {
      _periodicT?.cancel();
    }
  }

  void _startPeriodic() {
    _periodicT?.cancel();
    _periodicT = Timer.periodic(periodic, (_) => _auto());
  }

  void _onLocalWrite() {
    unawaited(_refresh());
    _debounceT?.cancel();
    _debounceT = Timer(debounce, _auto);
  }

  void _clearBackoff() {
    _backoffUntil = null;
    _retryT?.cancel();
  }

  // ---- triggers ----

  /// Manual / pull-to-refresh. Two quick calls share one run (the second guarantees one more pass).
  Future<void> syncNow() {
    _clearBackoff();
    return _kick();
  }

  void _auto() {
    final b = _backoffUntil;
    if (b != null && DateTime.now().isBefore(b)) return;
    _kick();
  }

  Future<void> _kick() {
    if (!isAuthenticated()) return Future.value();
    final r = _running;
    if (r != null) {
      _rerun = true;
      return r;
    }
    return _running = _loop().whenComplete(() => _running = null);
  }

  Future<void> _loop() async {
    var ok = true;
    do {
      _rerun = false;
      ok = await _runOnce();
    } while (_rerun && ok && isAuthenticated());
  }

  // ---- one run ----

  bool _alive(int gen) => gen == _gen && isAuthenticated();
  void _check(int gen) {
    if (!_alive(gen)) throw _Aborted();
  }

  Future<Database> _db(int gen) async {
    _check(gen);
    final d = await db.database;
    _check(gen);
    return d;
  }

  Future<bool> _runOnce() async {
    final gen = _gen;
    await _refresh(state: SyncState.syncing, gen: gen);
    try {
      await _push(gen);
      await _pull(gen);
      await _sweepAndUpload(gen);
      _failures = 0;
      _backoffUntil = null;
      _lastSyncedAt = DateTime.now();
      final d = await _db(gen);
      await d.insert('sync_state', {'key': 'lastSyncedAt', 'value': _lastSyncedAt!.toIso8601String()},
          conflictAlgorithm: ConflictAlgorithm.replace);
      await _refresh(state: SyncState.idle, gen: gen);
      return true;
    } on _Aborted {
      return false;
    } catch (e) {
      if (!_alive(gen)) return false; // e.g. DB closed by the logout wipe
      if (e is ApiException && e.status == 401) {
        _log.warning('Sync paused: session not accepted');
        await _refresh(state: SyncState.paused, gen: gen);
        return false;
      }
      _log.warning('Sync failed: ${e is ApiException ? e.status : e.runtimeType}');
      _failures++;
      final wait = backoffDelay(_failures,
          base: backoffBase, max: backoffMax, retryAfter: e is ApiException ? e.retryAfter : null, random: _random.nextDouble());
      _backoffUntil = DateTime.now().add(wait);
      _retryT?.cancel();
      _retryT = Timer(wait, _auto);
      await _refresh(state: SyncState.offline, gen: gen);
      return false;
    }
  }

  // ---- push ----

  Future<void> _push(int gen) async {
    while (true) {
      final d = await _db(gen);
      final rows = await d.query('outbox', where: "status = 'pending'", orderBy: 'seq', limit: batchSize);
      if (rows.isEmpty) return;
      final ops = rows.map(OutboxOp.fromRow).toList();
      // Persist "sent at least once" BEFORE the request: a crash mid-request leaves these ops frozen, so they
      // are resent byte-identical (same opId) and never merged with later edits.
      await d.rawUpdate('UPDATE outbox SET attempts = attempts + 1 WHERE seq IN (${ops.map((o) => o.seq).join(',')})');
      Json resp;
      try {
        resp = await transport.push([for (final o in ops) o.toWire()]);
      } on ApiException catch (e) {
        if (e.status == 401 || e.status == 429 || e.status >= 500 || e.status == 408 || e.status == 0) rethrow;
        // The server refuses the whole batch (400/403/413…): park its first op so the queue cannot spin.
        _check(gen);
        await _markFailed(d, ops.first, 'HTTP_${e.status}', e.message);
        await _refresh(gen: gen);
        continue;
      }
      _check(gen);
      final results = <String, Json>{
        for (final r in jList(resp['results']))
          if (r['opId'] is String) r['opId'] as String: r
      };
      var missing = false;
      await d.transaction((t) async {
        _check(gen);
        for (final op in ops) {
          final r = results[op.opId];
          if (r == null) {
            missing = true;
            continue;
          }
          await _applyResult(t, op, r);
        }
      });
      dataVersion.value++;
      await _refresh(gen: gen);
      if (missing) throw _BadResponse('missing results');
    }
  }

  Future<void> _applyResult(Transaction t, OutboxOp op, Json r) async {
    switch (r['status']) {
      case 'applied':
      case 'duplicate':
        await t.delete('outbox', where: 'seq = ?', whereArgs: [op.seq]);
        final record = jObj(r['record']);
        final spec = specsByEntity[op.entity];
        if (r['status'] == 'applied' && record != null && spec != null && op.op != 'delete') {
          // A newer local edit of the same row wins; its own push will bring the server version.
          final others = Sqflite.firstIntValue(await t.rawQuery(
                  'SELECT COUNT(*) FROM outbox WHERE entity = ? AND entityId = ?', [op.entity, op.entityId])) ??
              0;
          if (others == 0) {
            final row = spec.fromData(op.entityId, record);
            if (row != null) await _put(t, spec, row);
          }
        }
      case 'rejected':
        final e = jObj(r['error']);
        await _markFailed(t, op, jStr(e?['code'], 'REJECTED'), jStr(e?['message']));
      default:
        await _markFailed(t, op, 'UNKNOWN_STATUS', '${r['status']}');
    }
  }

  Future<void> _markFailed(DatabaseExecutor x, OutboxOp op, String code, String message) => x.update(
      'outbox', {'status': 'failed', 'lastError': jsonEncode({'code': code, 'message': message})},
      where: 'seq = ?', whereArgs: [op.seq]);

  // ---- pull ----

  Future<int> _cursor(DatabaseExecutor x) async {
    final r = await x.query('sync_state', where: "key = 'cursor'");
    return r.isEmpty ? 0 : int.tryParse('${r.first['value']}') ?? 0;
  }

  Future<void> _setState(DatabaseExecutor x, String key, String value) =>
      x.insert('sync_state', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> _pull(int gen) async {
    var resets = 0;
    while (true) {
      final d = await _db(gen);
      final cursor = await _cursor(d);
      final resp = await transport.pull(cursor, pageSize);
      _check(gen);
      if (resp['resetRequired'] == true) {
        if (++resets > 1) throw _BadResponse('repeated resetRequired');
        await d.transaction((t) async {
          _check(gen);
          // Keep rows that still have queued ops (an unpushed create exists nowhere else).
          for (final s in allSpecs) {
            // Photos not uploaded yet exist only on this phone: keep them too.
            await t.delete(s.table,
                where: 'id NOT IN (SELECT entityId FROM outbox WHERE entity = ?)${s.table == 'attachments' ? " AND uploadState != 'pending'" : ''}',
                whereArgs: [s.entity]);
          }
          await _setState(t, 'cursor', '0');
          await _setState(t, 'initialSyncDone', '0');
        });
        dataVersion.value++;
        await _refresh(gen: gen);
        continue;
      }
      final changes = jList(resp['changes']);
      final hasMore = resp['hasMore'] == true;
      var next = cursor;
      for (final c in changes) {
        next = max(next, jInt(c['rev']));
      }
      if (!hasMore) next = max(next, jInt(resp['rev']));
      await d.transaction((t) async {
        _check(gen);
        final locked = await Outbox.lockedKeys(t);
        for (final c in changes) {
          try {
            await _applyChange(t, c, locked);
          } catch (e) {
            if (e is _Aborted) rethrow;
            _log.warning('Skipped malformed change'); // one bad record must not block the page
          }
        }
        await _setState(t, 'cursor', '$next');
        if (!hasMore) await _setState(t, 'initialSyncDone', '1');
      });
      if (changes.isNotEmpty) dataVersion.value++;
      if (!hasMore) return;
      if (next <= cursor) return; // server made no progress: stop instead of spinning
    }
  }

  Future<void> _applyChange(Transaction t, Json c, Set<String> locked) async {
    final spec = specsByEntity[c['entity']];
    final id = jStr(c['id']);
    if (spec == null || id.isEmpty) return; // unknown entity from a newer server: ignore
    if (c['deleted'] == true) {
      // Delete wins over a local edit (D12): the row goes, its queued ops are dropped.
      await t.delete(spec.table, where: 'id = ?', whereArgs: [id]);
      await t.delete('outbox', where: 'entity = ? AND entityId = ?', whereArgs: [spec.entity, id]);
      return;
    }
    if (locked.contains('${spec.entity}/$id')) return; // local intent wins until pushed
    final data = jObj(c['data']);
    if (data == null) return;
    final row = spec.fromData(id, data);
    if (row != null) await _put(t, spec, row);
  }

  /// Insert-or-replace, except attachments: a row we already have keeps its local file/upload state (metadata is immutable).
  Future<void> _put(Transaction t, EntitySpec spec, Map<String, Object?> row) async {
    if (spec.table == 'attachments' &&
        (await t.query('attachments', columns: ['id'], where: 'id = ?', whereArgs: [row['id']])).isNotEmpty) {
      return;
    }
    await t.insert(spec.table, row, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---- attachments: cleanup + binary upload queue ----

  /// After push and pull: drop orphans, then upload the photos whose metadata the server already has. Network
  /// trouble rethrows (the run backs off); a permanent refusal parks that photo as `failed` (badge with Retry).
  Future<void> _sweepAndUpload(int gen) async {
    final blobs = this.blobs;
    try {
      await attachments.sweep();
    } catch (_) {} // housekeeping must never fail a sync
    if (blobs == null) return;
    for (final a in await attachments.uploadable()) {
      _check(gen);
      try {
        await blobs.upload(a.id, await attachments.bytesOf(a), a.sha256);
        await attachments.setUploadState(a.id, 'uploaded');
      } on ApiException catch (e) {
        if (e.status == 401 || e.status == 429 || e.status >= 500 || e.status == 408 || e.status == 0) rethrow;
        await attachments.setUploadState(a.id, 'failed'); // 404 (not on the server), 409, 413, 415, 422
      } on FileSystemException {
        await attachments.setUploadState(a.id, 'failed'); // the bytes vanished from this phone
      }
      dataVersion.value++;
      await _refresh(gen: gen);
    }
  }

  // ---- failed-op API (Settings → Sync → Needs attention) ----

  Future<List<OutboxOp>> failedOps() async {
    final d = await db.database;
    return (await d.query('outbox', where: "status = 'failed'", orderBy: 'seq')).map(OutboxOp.fromRow).toList();
  }

  /// Requeue a failed op unchanged.
  Future<void> retry(String opId) async {
    final d = await db.database;
    await d.update('outbox', {'status': 'pending', 'attempts': 0, 'lastError': null},
        where: "opId = ? AND status = 'failed'", whereArgs: [opId]);
    await _refresh();
    unawaited(syncNow());
  }

  /// Drop a failed op and undo its local effect: a never-synced create loses its row; an edit/delete is
  /// reverted by re-pulling from rev 0 (the contract has no get-by-id).
  Future<void> discard(String opId) async {
    final d = await db.database;
    var repull = false;
    await d.transaction((t) async {
      final rows = await t.query('outbox', where: 'opId = ?', whereArgs: [opId]);
      if (rows.isEmpty) return;
      final op = OutboxOp.fromRow(rows.first);
      if (op.op == 'create') {
        final spec = specsByEntity[op.entity]!;
        await t.delete(spec.table, where: 'id = ?', whereArgs: [op.entityId]);
        await t.delete('outbox', where: 'entity = ? AND entityId = ?', whereArgs: [op.entity, op.entityId]);
      } else {
        await t.delete('outbox', where: 'seq = ?', whereArgs: [op.seq]);
        await _setState(t, 'cursor', '0');
        repull = true;
      }
    });
    dataVersion.value++;
    await _refresh();
    if (repull) unawaited(syncNow());
  }

  /// Removes every synced row, the outbox and the cursor (account switch / sign-out of this device's data).
  Future<void> clearAll() async {
    stop();
    final d = await db.database;
    await d.transaction((t) async {
      for (final s in allSpecs) {
        await t.delete(s.table);
      }
      await t.delete('outbox');
      await t.delete('sync_state');
      await t.delete('tx_history'); // local change log belongs to the account being cleared
      await clearCurrencySnapshot(t);
    });
    dataVersion.value++;
  }

  // ---- status ----

  Future<void> _refresh({SyncState? state, int? gen}) async {
    if (gen != null && !_alive(gen)) return;
    try {
      final d = await db.database;
      final pending = await Outbox.count(d, 'pending'), failed = await Outbox.count(d, 'failed');
      final uploads = await LocalAttachmentRepository.pendingUploads(d);
      final st = {for (final r in await d.query('sync_state')) r['key'] as String: r['value'] as String?};
      if (gen != null && !_alive(gen)) return;
      status.value = SyncStatus(
        state: state ?? status.value.state,
        pending: pending,
        failed: failed,
        pendingUploads: uploads,
        lastSyncedAt: _lastSyncedAt ?? DateTime.tryParse(st['lastSyncedAt'] ?? ''),
        initialSyncDone: st['initialSyncDone'] == '1',
      );
    } catch (_) {
      if (state != null) status.value = SyncStatus(state: state, lastSyncedAt: _lastSyncedAt);
    }
  }
}
