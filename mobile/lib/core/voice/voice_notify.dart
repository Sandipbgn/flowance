import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'voice_note.dart';

final _plugin = FlutterLocalNotificationsPlugin();

/// "Your voice note is ready" on the phone, only when the app is processing it (so only while the app is open or just resumed).
/// Never shows amounts or words from the recording. Best effort: any failure is ignored (the Home banner is the real signal).
Future<void> notifyVoiceReady(VoiceNote note) async {
  try {
    await _plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
    ));
    await _plugin.show(
      2,
      'Voice note ready to review',
      'Open Flowance to check it before it is saved.',
      const NotificationDetails(
        android: AndroidNotificationDetails('voice_ready', 'Voice notes', channelDescription: 'When a voice note is ready to review', visibility: NotificationVisibility.private),
        iOS: DarwinNotificationDetails(),
      ),
    );
  } catch (_) {}
}
