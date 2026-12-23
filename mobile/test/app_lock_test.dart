import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flowance/core/services/app_lock_service.dart';

void main() {
  late DateTime now;
  var authOk = true;
  AppLockService make({bool supported = true}) => AppLockService(
        authenticator: (_) async => authOk,
        supportCheck: () async => supported,
        clock: () => now,
      );

  setUp(() {
    now = DateTime(2026, 12, 19, 12);
    authOk = true;
    SharedPreferences.setMockInitialValues({});
  });

  test('off by default and never locks', () async {
    final s = make();
    await s.load();
    s.onPaused();
    now = now.add(const Duration(minutes: 10));
    s.onResumed();
    expect(s.enabled, false);
    expect(s.locked, false);
  });

  test('turning on needs a successful check and then survives a restart locked', () async {
    final s = make();
    await s.load();
    authOk = false;
    expect(await s.setEnabled(true), false);
    expect(s.enabled, false);
    authOk = true;
    expect(await s.setEnabled(true), true);
    expect(s.locked, false);
    final restarted = make();
    await restarted.load();
    expect(restarted.enabled, true);
    expect(restarted.locked, true); // a cold start asks again
  });

  test('locks only after the grace period away, and unlock needs authentication', () async {
    final s = make();
    await s.load();
    await s.setEnabled(true);
    s.onPaused();
    now = now.add(const Duration(seconds: 10));
    s.onResumed();
    expect(s.locked, false);
    s.onPaused();
    now = now.add(const Duration(seconds: 45));
    s.onResumed();
    expect(s.locked, true);
    authOk = false;
    await s.unlock();
    expect(s.locked, true);
    authOk = true;
    await s.unlock();
    expect(s.locked, false);
  });

  test('cannot be enabled on a phone with no screen lock', () async {
    final s = make(supported: false);
    await s.load();
    expect(await s.setEnabled(true), false);
    expect(s.enabled, false);
  });

  test('setting the clock back does not defeat the timeout', () async {
    SharedPreferences.setMockInitialValues({'appLock': true});
    final s = make();
    await s.load();
    await s.unlock();
    s.onPaused();
    now = now.subtract(const Duration(hours: 2));
    s.onResumed();
    expect(s.locked, true);
  });
}
