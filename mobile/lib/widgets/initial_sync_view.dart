import 'package:flutter/material.dart';
import '../core/constants/app_theme.dart';
import '../core/sync/sync_engine.dart';

/// One-time "Setting up your data" screen body, for the first pull on a new device (D14).
/// Home shows it only while [shouldShow] is true; afterwards sync is invisible.
class InitialSyncView extends StatelessWidget {
  const InitialSyncView({super.key});

  /// Block only when the first full pull is running AND there is nothing local to show yet.
  static bool shouldShow(SyncStatus s, {required bool localEmpty}) => s.initialSyncing && localEmpty;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(width: 44, height: 44, child: CircularProgressIndicator(strokeWidth: 3.5)),
          const SizedBox(height: 24),
          Text('Setting up your data', style: t.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text('Bringing your transactions, accounts and budgets onto this phone. This only happens once.',
              style: t.bodySmall?.copyWith(color: AppTheme.sub(context)), textAlign: TextAlign.center),
        ]),
      ),
    );
  }
}
