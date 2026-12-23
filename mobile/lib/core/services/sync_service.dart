import 'package:flutter/foundation.dart';
import '../local/db_provider.dart';
import '../sync/connectivity.dart';
import '../sync/sync_engine.dart';
import '../sync/transport.dart';
import 'api_client.dart';
import 'auth_service.dart';

export '../sync/outbox.dart' show OutboxOp;
export '../sync/sync_engine.dart' show SyncEngine, SyncState, SyncStatus;

/// App-level owner of the [SyncEngine]: starts it when a session exists, stops it when it ends, and keeps
/// the old `sync()` / `clearLocalData()` / `isSyncing` surface alive for existing screens.
/// New UI code should use [engine] (status, failed ops) and the local repositories.
class SyncService {
  final AuthService auth;
  final SyncEngine engine;
  final ValueNotifier<bool> isSyncing = ValueNotifier<bool>(false);
  final ValueNotifier<DateTime?> lastSynced = ValueNotifier<DateTime?>(null);
  String? lastError;

  SyncService({required ApiClient api, required this.auth, DBProvider? db, SyncEngine? engine})
      : engine = engine ??
            SyncEngine(
              db: db ?? DBProvider(),
              transport: ApiSyncTransport(api),
              isAuthenticated: () => auth.isAuthenticated,
              connectivity: PlusConnectivityHint(),
            ) {
    this.engine.status.addListener(() {
      final s = this.engine.status.value;
      isSyncing.value = s.state == SyncState.syncing;
      lastSynced.value = s.lastSyncedAt;
    });
    auth.addListener(_onAuth);
    _onAuth();
  }

  ValueNotifier<SyncStatus> get status => engine.status;

  void _onAuth() => auth.isAuthenticated ? engine.start() : engine.stop();

  /// Never throws. Safe to call repeatedly (single-flight).
  Future<void> sync() => engine.syncNow();

  /// Wipes synced tables, outbox and cursor. [pushFirst] tries one last sync so nothing waiting is lost.
  /// (Logout itself wipes the whole DB file via `wipeLocalData`.)
  Future<void> clearLocalData({bool pushFirst = true}) async {
    if (pushFirst) await engine.syncNow();
    await engine.clearAll();
    lastSynced.value = null;
  }
}
