import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import '../core/sync/sync_engine.dart';

/// Re-runs [reloadFromSync] whenever sync wrote into the local tables (pull page / push result),
/// so list screens stay fresh without polling. A no-op when no [SyncEngine] is provided (tests).
mixin ReloadOnSync<T extends StatefulWidget> on State<T> {
  Future<void> reloadFromSync();

  ValueNotifier<int>? _dataVersion;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = Provider.of<SyncEngine?>(context, listen: false)?.dataVersion;
    if (identical(v, _dataVersion)) return;
    _dataVersion?.removeListener(_onData);
    _dataVersion = v;
    v?.addListener(_onData);
  }

  void _onData() {
    if (mounted) reloadFromSync();
  }

  @override
  void dispose() {
    _dataVersion?.removeListener(_onData);
    super.dispose();
  }
}
