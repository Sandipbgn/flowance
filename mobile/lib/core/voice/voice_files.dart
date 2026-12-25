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
  return p.join(d.path, 'v_${DateTime.now().microsecondsSinceEpoch}.wav');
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

  /// Queue: keep a recording for a later upload. [read] does not delete; [paths] lists what is on disk (orphan cleanup).
  Future<String> put(Uint8List bytes);
  Future<Uint8List?> read(String path);
  Future<List<String>> paths();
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
  @override
  Future<String> put(Uint8List bytes) async {
    final path = await newVoiceFilePath();
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  @override
  Future<Uint8List?> read(String path) async {
    try {
      return await File(path).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<String>> paths() async {
    try {
      final d = await _dir();
      return await d.exists() ? [for (final f in d.listSync()) if (f is File) f.path] : [];
    } catch (_) {
      return [];
    }
  }
}
