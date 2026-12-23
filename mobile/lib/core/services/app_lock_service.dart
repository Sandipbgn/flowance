import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef Authenticator = Future<bool> Function(String reason);

/// Optional app lock: fingerprint, face or the phone's own PIN/pattern when the app is opened
/// or comes back after [grace] in the background. Off by default.
class AppLockService extends ChangeNotifier {
  AppLockService({
    Authenticator? authenticator,
    Future<bool> Function()? supportCheck,
    DateTime Function()? clock,
    this.grace = const Duration(seconds: 30),
  })  : _authenticate = authenticator ?? _platformAuthenticate,
        _checkSupport = supportCheck ?? _platformSupport,
        _now = clock ?? DateTime.now;

  static final _local = LocalAuthentication();
  static const _key = 'appLock';

  static Future<bool> _platformAuthenticate(String reason) async {
    try {
      // Biometrics first; the system falls back to the phone's PIN/pattern.
      return await _local.authenticate(localizedReason: reason, options: const AuthenticationOptions(stickyAuth: true));
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _platformSupport() async {
    try {
      return await _local.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  final Authenticator _authenticate;
  final Future<bool> Function() _checkSupport;
  final DateTime Function() _now;
  final Duration grace;

  bool _enabled = false;
  bool _locked = false;
  bool _supported = false;
  bool _authenticating = false;
  DateTime? _leftAt;

  bool get enabled => _enabled;
  bool get locked => _locked;
  bool get supported => _supported;

  /// Read the saved setting. Call before runApp so a locked app never flashes its content.
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _supported = await _checkSupport();
    _enabled = _supported && (prefs.getBool(_key) ?? false);
    _locked = _enabled;
    notifyListeners();
  }

  /// Turning it on asks for one successful authentication first, so you cannot lock yourself out.
  Future<bool> setEnabled(bool on) async {
    if (on) {
      if (!_supported || !await _authenticatingCall('Confirm to turn on app lock')) return false;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, on);
    _enabled = on;
    _locked = false;
    notifyListeners();
    return true;
  }

  void onPaused() {
    if (_authenticating) return; // the system prompt itself pauses the app
    _leftAt = _now();
  }

  void onResumed() {
    if (!_enabled || _locked || _authenticating) return;
    final left = _leftAt;
    // A negative gap means the clock was set back: treat as expired, never as "just left".
    if (left != null && (_now().difference(left) >= grace || _now().isBefore(left))) {
      _locked = true;
      notifyListeners();
    }
  }

  Future<void> unlock() async {
    if (!_locked || _authenticating) return;
    if (await _authenticatingCall('Unlock Flowance')) {
      _locked = false;
      _leftAt = null;
      notifyListeners();
    }
  }

  Future<bool> _authenticatingCall(String reason) async {
    _authenticating = true;
    try {
      return await _authenticate(reason);
    } finally {
      _authenticating = false;
    }
  }
}
