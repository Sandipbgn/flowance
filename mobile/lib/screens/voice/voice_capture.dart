import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../core/voice/voice_models.dart';
import '../../core/voice/voice_recorder.dart';
import '../../core/voice/voice_service.dart';

enum CaptureStage { ready, askingPermission, denied, recording, recorded, uploading, error, queued, done }

/// Everything the recorder sheet does, without any widget: permission, recording (with cap, minimum length, interruptions),
/// upload (cancellable) and cleanup. The sheet only renders [stage]. The audio file is read into memory and deleted at once
/// when recording stops, so nothing stays on disk while the upload runs; the bytes are dropped on cancel, success and dispose.
class VoiceCaptureController extends ChangeNotifier {
  VoiceCaptureController({required this.service, required this.loadContext, this.tick = const Duration(milliseconds: 200)});

  final VoiceService service;
  final Future<Map<String, dynamic>> Function() loadContext;
  final Duration tick;

  CaptureStage stage = CaptureStage.ready;
  Duration elapsed = Duration.zero;
  final level = ValueNotifier<double>(0);
  VoiceError? error;
  String? notice; // one line shown above the buttons (too short, interrupted, cap reached)
  bool permanentlyDenied = false;
  VoiceResult? result;

  VoiceRecorder? _rec;
  String? _path;
  Timer? _timer;
  StreamSubscription<double>? _levelSub;
  StreamSubscription<void>? _intSub;
  Uint8List? _bytes;
  DateTime _recordedAt = DateTime.now();
  Duration _heard = Duration.zero;
  Completer<void>? _abort;
  bool _cancelled = false, _disposed = false;

  int get maxSeconds => service.maxSeconds;

  void _set(CaptureStage s) {
    if (_disposed) return;
    stage = s;
    notifyListeners();
  }

  Future<void> begin() async {
    if (stage == CaptureStage.recording || stage == CaptureStage.uploading) return;
    notice = null;
    error = null;
    _set(CaptureStage.askingPermission);
    final access = await service.permission.request();
    if (_disposed || _cancelled) return;
    if (access != MicAccess.granted) {
      permanentlyDenied = access == MicAccess.permanentlyDenied;
      return _set(CaptureStage.denied);
    }
    try {
      _path = await service.store.newPath();
      final rec = _rec = service.recorderFactory();
      await rec.start(_path!);
      _levelSub = rec.level.listen((v) => level.value = v);
      _intSub = rec.interrupted.listen((_) => stop(interrupted: true));
    } catch (_) {
      await _releaseRecorder(discard: true);
      error = const VoiceError(VoiceFailure.other);
      notice = 'The microphone could not be started. Is another app using it?';
      return _set(CaptureStage.ready);
    }
    elapsed = Duration.zero;
    _recordedAt = DateTime.now();
    _timer = Timer.periodic(tick, (_) {
      elapsed += tick;
      if (elapsed.inSeconds >= maxSeconds) {
        stop(capReached: true);
      } else {
        notifyListeners();
      }
    });
    _set(CaptureStage.recording);
  }

  /// Stop pressed, cap reached, or the system took the microphone ([interrupted]). What was recorded is kept.
  Future<void> stop({bool interrupted = false, bool capReached = false}) async {
    if (stage != CaptureStage.recording) return;
    _timer?.cancel();
    final heard = _heard = elapsed;
    final path = await _rec?.stop();
    await _releaseRecorder();
    if (heard.inSeconds < kVoiceMinSeconds) {
      await service.store.delete(path ?? _path);
      notice = interrupted ? 'The recording was interrupted before it caught anything. Please try again.' : 'That was too short. Tap the microphone and say a little more.';
      elapsed = Duration.zero;
      return _set(CaptureStage.ready);
    }
    _bytes = path == null ? null : await service.store.takeBytes(path);
    await service.store.delete(path ?? _path);
    _path = null;
    if (_bytes == null || _bytes!.isEmpty) {
      error = const VoiceError(VoiceFailure.badAudio);
      return _set(CaptureStage.error);
    }
    if (interrupted) {
      notice = 'The recording was interrupted. We kept what you said so far (${fmtDuration(heard)}).';
      return _set(CaptureStage.recorded);
    }
    if (capReached) notice = 'You reached the ${fmtDuration(Duration(seconds: maxSeconds))} limit. Sending what you recorded.';
    await send();
  }

  /// The app left the foreground (home button, another app). Android and iOS stop microphone access in the background.
  Future<void> onBackgrounded() => stop(interrupted: true);

  Future<void> send() async {
    final bytes = _bytes;
    if (bytes == null) return _set(CaptureStage.ready);
    if (bytes.length > (service.status?.maxBytes ?? 6 * 1024 * 1024)) {
      error = const VoiceError(VoiceFailure.tooLarge);
      _bytes = null;
      return _set(CaptureStage.error);
    }
    error = null;
    _abort = Completer<void>();
    _set(CaptureStage.uploading);
    try {
      final ctx = await loadContext();
      final r = await service.parse(bytes, ctx, abort: _abort!.future);
      if (_cancelled || _disposed) return;
      result = r;
      _bytes = null;
      _set(CaptureStage.done);
    } catch (e) {
      if (_cancelled || _disposed) return;
      error = mapVoiceError(e);
      // Offline or a hiccup on the server: keep the recording and send it later (it is reviewed before anything is saved).
      final q = service.queue;
      if (error!.retryable && q != null) {
        final kept = await q.enqueue(bytes, recordedAt: _recordedAt, duration: _heard);
        if (_cancelled || _disposed) return;
        if (kept) {
          _bytes = null;
          return _set(CaptureStage.queued);
        }
        error = const VoiceError(VoiceFailure.queueFull);
      }
      if (!error!.retryable) _bytes = null;
      _set(CaptureStage.error);
    }
  }

  /// Back to the start (after "too short", "record again", or a failure that cannot be retried).
  void reset() {
    _bytes = null;
    error = null;
    notice = null;
    elapsed = Duration.zero;
    _set(CaptureStage.ready);
  }

  /// Cancel at any stage: aborts the upload, discards the recording.
  Future<void> cancel() async {
    _cancelled = true;
    if (_abort != null && !_abort!.isCompleted) _abort!.complete();
    _timer?.cancel();
    final path = _path;
    await _releaseRecorder(discard: true);
    await service.store.delete(path);
    _path = null;
    _bytes = null;
  }

  Future<void> _releaseRecorder({bool discard = false}) async {
    // not awaited: cancelling a stream subscription has nothing to wait for here
    _levelSub?.cancel();
    _intSub?.cancel();
    _levelSub = _intSub = null;
    final r = _rec;
    _rec = null;
    if (r != null) {
      try {
        if (discard) await r.cancel();
      } catch (_) {}
      try {
        await r.dispose();
      } catch (_) {}
    }
    if (!_disposed) level.value = 0;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    if (_abort != null && !_abort!.isCompleted) _abort!.complete();
    final path = _path;
    _bytes = null;
    _releaseRecorder(discard: true).whenComplete(() => service.store.delete(path));
    level.dispose();
    super.dispose();
  }
}

String fmtDuration(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
