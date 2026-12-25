import 'dart:async';
import 'dart:io' show Platform;
import 'package:permission_handler/permission_handler.dart' show Permission, openAppSettings, PermissionCheckShortcuts;
import 'package:record/record.dart';

/// The microphone, behind an interface so tests never touch hardware.
abstract class VoiceRecorder {
  /// Starts writing a 16 kHz mono WAV file (the phone's AAC output was rejected by Gemini as corrupt; see docs/decisions/phase5-voice-mobile.md) at [path].
  Future<void> start(String path);

  /// Stops and returns the file path (null when nothing was recorded).
  Future<String?> stop();

  /// Stops and discards.
  Future<void> cancel();

  /// Loudness 0..1, about 10 times a second while recording.
  Stream<double> get level;

  /// Fires when the system stopped or paused the recording (phone call, another app took the microphone).
  Stream<void> get interrupted;
  Future<void> dispose();
}

enum MicAccess { granted, denied, permanentlyDenied }

/// Microphone permission and a way to the system settings page for the permanently denied case.
abstract class MicPermission {
  /// Asks (the system dialog appears only when the OS still allows it) and reports where things stand.
  Future<MicAccess> request();
  Future<bool> openSettings();
}

/// `record` asks for (and reports) the permission itself on both platforms; `permission_handler` is used only to tell
/// "denied" from "denied for good" on Android and to open the app's settings page.
class SystemMicPermission implements MicPermission {
  @override
  Future<MicAccess> request() async {
    final rec = AudioRecorder();
    try {
      if (await rec.hasPermission()) return MicAccess.granted;
    } finally {
      await rec.dispose();
    }
    // iOS shows its dialog once; every later "no" can only be changed in Settings.
    if (Platform.isIOS) return MicAccess.permanentlyDenied;
    return await Permission.microphone.isPermanentlyDenied ? MicAccess.permanentlyDenied : MicAccess.denied;
  }

  @override
  Future<bool> openSettings() => openAppSettings();
}

/// 16 kHz mono AAC-LC at 32 kbps: speech quality for the model, about 240 KB a minute (3 minutes ~ 720 KB, far below the 6 MB cap).
class RecordPackageRecorder implements VoiceRecorder {
  final AudioRecorder _rec = AudioRecorder();
  final _level = StreamController<double>.broadcast();
  final _interrupted = StreamController<void>.broadcast();
  StreamSubscription<Amplitude>? _amp;
  StreamSubscription<RecordState>? _state;

  @override
  Stream<double> get level => _level.stream;
  @override
  Stream<void> get interrupted => _interrupted.stream;

  @override
  Future<void> start(String path) async {
    await _rec.start(
      const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1, noiseSuppress: true),
      path: path,
    );
    // dBFS (-160..0) -> 0..1, quiet room about 0.1, speech 0.5 and up.
    _amp = _rec.onAmplitudeChanged(const Duration(milliseconds: 100)).listen((a) => _level.add(((a.current + 50) / 50).clamp(0.0, 1.0)));
    _state = _rec.onStateChanged().listen((s) {
      if (s == RecordState.pause) _interrupted.add(null);
    });
  }

  @override
  Future<String?> stop() async {
    await _detach();
    return _rec.stop();
  }

  @override
  Future<void> cancel() async {
    await _detach();
    await _rec.cancel();
  }

  Future<void> _detach() async {
    await _amp?.cancel();
    await _state?.cancel();
    _amp = _state = null;
  }

  @override
  Future<void> dispose() async {
    await _detach();
    await _level.close();
    await _interrupted.close();
    await _rec.dispose();
  }
}
