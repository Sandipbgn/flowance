import 'package:shared_preferences/shared_preferences.dart';
import '../local/db_provider.dart';
import '../repositories/attachment_files.dart' show deleteAttachmentFiles;
import '../voice/voice_files.dart' show deleteVoiceFiles;
import 'export_service.dart' show deleteExportFiles;
import 'secure_store.dart';

/// Preferences that belong to the device, not the account.
const _deviceKeys = {'appLock'};

/// Removes everything this account left on the device: database, tokens and cached profile,
/// SharedPreferences caches, exported CSV files. Each step is independent; one failing never
/// stops the others.
Future<void> wipeLocalData() async {
  Future<void> step(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {}
  }

  await step(() => DBProvider().deleteFiles());
  await step(() => secureStore.deleteAll());
  await step(() async {
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().toList()) {
      if (!_deviceKeys.contains(k)) await p.remove(k);
    }
  });
  await step(deleteExportFiles);
  await step(deleteAttachmentFiles);
  await step(deleteVoiceFiles);
}
