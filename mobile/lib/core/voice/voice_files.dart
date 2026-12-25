import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Tests point this at a temp directory.
@visibleForTesting
Future<Directory> Function()? voiceDirOverride;

Future<Directory> _dir() async => voiceDirOverride != null ? await voiceDirOverride!() : Directory(p.join((await getApplicationSupportDirectory()).path, 'voice'));

/// <application support>/voice: app-private (never shared storage or the gallery); Android does not back it up (allowBackup=false).
Future<String> newVoiceFilePath() async {
  final d = await _dir();
  await d.create(recursive: true);
  return p.join(d.path, 'v_${DateTime.now().microsecondsSinceEpoch}.m4a');
}

Future<void> deleteVoiceFile(String? path) async {
  if (path == null) return;
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

/// Logout, and at app start (a crash or kill while recording leaves an orphan).
Future<void> deleteVoiceFiles() async {
  try {
    final d = await _dir();
    if (await d.exists()) await d.delete(recursive: true);
  } catch (_) {}
}

/// Where recordings live while they exist. The disk one is the real thing; tests use an in-memory one.
abstract class VoiceStore {
  Future<String> newPath();

  /// The bytes of the finished recording, which is deleted in the same step (nothing stays on disk during the upload).
  Future<Uint8List?> takeBytes(String path);
  Future<void> delete(String? path);
}

class DiskVoiceStore implements VoiceStore {
  const DiskVoiceStore();
  @override
  Future<String> newPath() => newVoiceFilePath();
  @override
  Future<Uint8List?> takeBytes(String path) async {
    try {
      return await File(path).readAsBytes();
    } catch (_) {
      return null;
    } finally {
      await deleteVoiceFile(path);
    }
  }

  @override
  Future<void> delete(String? path) => deleteVoiceFile(path);
}
