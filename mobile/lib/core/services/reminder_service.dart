import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Daily "log today's spending" reminder at 8 pm, scheduled on the phone (no push server needed).
class ReminderService {
  static const _id = 1;
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> _init() async {
    if (_ready) return;
    tzdata.initializeTimeZones();
    await _plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
    ));
    _ready = true;
  }

  /// Turns the reminder on or off. With [ask] true it requests the notification permission
  /// (use it when the user flips the switch); at app start it only reschedules if already allowed.
  /// Returns false when it could not be scheduled (permission denied).
  Future<bool> apply(bool enabled, {bool ask = false}) async {
    try {
      await _init();
      if (!enabled) {
        await _plugin.cancel(_id);
        return true;
      }
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      bool allowed = await android?.areNotificationsEnabled() ?? true;
      if (!allowed && ask) {
        allowed = await android?.requestNotificationsPermission() ?? (await ios?.requestPermissions(alert: true, sound: true) ?? true);
      }
      if (!allowed) return false;

      final now = DateTime.now();
      var at = DateTime(now.year, now.month, now.day, 20);
      if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
      // Scheduled by instant and repeated at the same time of day. Opening the app re-schedules, which
      // keeps it at 8 pm local time across clock changes.
      await _plugin.zonedSchedule(
        _id,
        "Log today's spending",
        'Add what you spent today so your budget stays accurate.',
        tz.TZDateTime.from(at, tz.UTC),
        const NotificationDetails(
          // private: on the lock screen Android shows only the app name, never the text (which has no amounts anyway)
          android: AndroidNotificationDetails('daily_reminder', 'Daily reminder',
              channelDescription: 'A nightly nudge to log your spending', visibility: NotificationVisibility.private),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.time,
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
