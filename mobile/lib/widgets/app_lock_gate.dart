import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../core/constants/app_theme.dart';
import '../core/services/app_lock_service.dart';

/// Covers the whole app with a lock screen while [AppLockService.locked] is true,
/// and tells the service when the app leaves and returns.
class AppLockGate extends StatefulWidget {
  final Widget child;
  const AppLockGate({super.key, required this.child});

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  bool _prompted = false;
  bool _covered = false; // iOS/Android task-switcher snapshot cover
  bool? _secure;
  static const _privacy = MethodChannel('flowance/privacy');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final lock = context.read<AppLockService>();
    if (state == AppLifecycleState.paused) lock.onPaused();
    if (state == AppLifecycleState.resumed) lock.onResumed();
    // `inactive` comes right before the OS takes the app-switcher snapshot: hide the content first.
    final cover = lock.enabled && state != AppLifecycleState.resumed;
    if (cover != _covered) setState(() => _covered = cover);
  }

  @override
  Widget build(BuildContext context) {
    final lock = context.watch<AppLockService>();
    if (lock.locked && !_prompted) {
      _prompted = true;
      // Ask straight away; the button is there if the prompt is dismissed.
      WidgetsBinding.instance.addPostFrameCallback((_) => lock.unlock());
    }
    if (!lock.locked) _prompted = false;
    // Android: FLAG_SECURE hides the recents thumbnail and blocks screenshots while the lock is on.
    if (_secure != lock.enabled) {
      _secure = lock.enabled;
      _privacy.invokeMethod<void>('setSecure', lock.enabled).catchError((_) {}); // no channel in tests / on iOS
    }

    return Stack(children: [
      widget.child,
      if (lock.locked || _covered)
        Positioned.fill(
          child: Material(
            color: AppTheme.indigo,
            child: SafeArea(
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.lock_outline, color: Colors.white, size: 56),
                  const SizedBox(height: 16),
                  const Text('Flowance is locked', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  const Text('Unlock to see your money', style: TextStyle(color: Colors.white, fontSize: 14)),
                  const SizedBox(height: 28),
                  if (lock.locked) ElevatedButton(
                    onPressed: lock.unlock,
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: AppTheme.indigo),
                    child: const Text('Unlock'),
                  ),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}
