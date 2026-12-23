import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/constants/app_theme.dart';
import '../core/routes/app_router.dart';
import '../core/services/sync_service.dart';
import '../core/sync/outbox.dart';

/// The engine if the app provides one (tests and previews may not).
SyncEngine? engineOf(BuildContext context) {
  try {
    return Provider.of<SyncEngine>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}

/// Text of the chip, or null when nothing needs saying. Pure, unit tested.
String syncChipLabel(SyncStatus s) {
  if (s.failed > 0) return '${s.failed} need attention';
  if (s.state == SyncState.syncing) return 'Syncing…';
  final away = s.state == SyncState.offline || s.state == SyncState.paused;
  if (s.pending > 0) return away ? 'Offline · ${s.pending} waiting' : '${s.pending} waiting';
  return away ? 'Offline' : 'Synced';
}

/// Compact sync state for the Home header and Activity app bar (OFFLINE_FIRST.md D16).
/// Never blocks anything; only "need attention" is tappable.
class SyncChip extends StatelessWidget {
  /// True on the gradient header (white text).
  final bool onDark;
  const SyncChip({super.key, this.onDark = false});

  @override
  Widget build(BuildContext context) {
    final engine = engineOf(context);
    if (engine == null) return const SizedBox.shrink();
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: engine.status,
      builder: (context, s, _) {
        final label = syncChipLabel(s);
        final attention = s.failed > 0;
        final syncing = s.state == SyncState.syncing && !attention;
        final fg = attention ? AppTheme.warningColor : (onDark ? Colors.white : AppTheme.sub(context));
        final chip = Container(
          key: const ValueKey('sync_chip'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: onDark ? Colors.white.withOpacity(0.16) : fg.withOpacity(0.1),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (syncing)
              SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.6, color: fg))
            else
              Icon(attention ? Icons.error_outline : (label == 'Synced' ? Icons.check : Icons.cloud_off_outlined), size: 13, color: fg),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: fg)),
          ]),
        );
        return Semantics(
          button: attention,
          label: 'Sync: $label',
          excludeSemantics: true,
          child: attention
              ? InkWell(borderRadius: BorderRadius.circular(14), onTap: () => Navigator.of(context).pushNamed(AppRoutes.syncStatus), child: chip)
              : chip,
        );
      },
    );
  }
}

/// Reloads a screen when sync applied data (pull/push result) or any local write happened.
/// Bursts in the same event-loop turn collapse into one [reloadLocal].
mixin LocalDataRefresh<T extends StatefulWidget> on State<T> {
  Future<void> reloadLocal();

  SyncEngine? _engine;
  bool _queued = false;

  @override
  void initState() {
    super.initState();
    Outbox.changes.addListener(_ping);
    _engine = engineOf(context);
    _engine?.dataVersion.addListener(_ping);
  }

  @override
  void dispose() {
    Outbox.changes.removeListener(_ping);
    _engine?.dataVersion.removeListener(_ping);
    super.dispose();
  }

  void _ping() {
    if (_queued) return;
    _queued = true;
    Future.microtask(() {
      _queued = false;
      if (mounted) reloadLocal();
    });
  }
}
