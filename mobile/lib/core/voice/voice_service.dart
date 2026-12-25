import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/finance_api.dart';
import '../services/secure_http.dart' show ApiException;
import 'voice_files.dart' show VoiceStore, DiskVoiceStore;
import 'voice_models.dart';
import 'voice_queue.dart';
import 'voice_recorder.dart';

const kVoiceConsentKey = 'voice_consent'; // bool; absent = never asked. Removed on logout with the other account caches.
const kVoiceStatusKey = 'voice_status'; // last answer of GET /voice/status, so the mic is still there when the app starts offline
const kVoiceMaxSeconds = 180;
const kVoiceMinSeconds = 1;

/// Why a voice request failed, in the words the screen needs.
enum VoiceFailure { queueFull, offline, rateLimited, disabled, tooLarge, badAudio, badOutput, silent, busy, providerError, timeout, other }

class VoiceError implements Exception {
  final VoiceFailure kind;
  final Duration? retryAfter;
  const VoiceError(this.kind, {this.retryAfter});

  /// "Try again" is offered only for these; a full queue is not one (the user has to wait for the others to be sent).
  bool get retryable => kind == VoiceFailure.offline || kind == VoiceFailure.rateLimited || kind == VoiceFailure.busy || kind == VoiceFailure.providerError || kind == VoiceFailure.timeout || kind == VoiceFailure.other;

  /// Plain language, never shows server text (it can contain anything).
  String get message => switch (kind) {
        VoiceFailure.queueFull => 'You already have 20 voice notes waiting to be sent. Please wait until some are processed.',
        VoiceFailure.offline => 'Voice notes need an internet connection. Your recording is not saved.',
        VoiceFailure.rateLimited => 'You have sent a lot of voice notes. Please wait a minute and try again.',
        VoiceFailure.disabled => 'Voice entry is not available right now.',
        VoiceFailure.tooLarge => 'That recording is too long to send. Please record a shorter note.',
        VoiceFailure.badAudio => 'We could not read that recording. Please try again.',
        VoiceFailure.badOutput => 'We could not understand that recording. Please try again.',
        VoiceFailure.silent => 'We could not hear anything. Please try again, closer to the microphone.',
        VoiceFailure.busy => 'Voice entry is busy right now. Please try again in a minute.',
        VoiceFailure.providerError => 'The voice service had a problem. Please try again.',
        VoiceFailure.timeout => 'This took too long. Please try again.',
        VoiceFailure.other => 'Something went wrong. Please try again.',
      };
}

VoiceError mapVoiceError(Object e) {
  if (e is VoiceError) return e;
  if (e is ApiException) {
    if (e.status == 429) return VoiceError(VoiceFailure.rateLimited, retryAfter: e.retryAfter);
    if (e.status == 413 || e.code == 'VOICE_TOO_LARGE') return const VoiceError(VoiceFailure.tooLarge);
    if (e.status == 400 && e.code == 'VOICE_BAD_AUDIO') return const VoiceError(VoiceFailure.badAudio);
    if (e.status == 422 && e.code == 'VOICE_BAD_OUTPUT') return const VoiceError(VoiceFailure.badOutput);
    if (e.status == 422 && e.code == 'VOICE_SILENT') return const VoiceError(VoiceFailure.silent);
    if (e.status == 503 && e.code == 'VOICE_BUSY') return VoiceError(VoiceFailure.busy, retryAfter: e.retryAfter);
    if (e.status == 503 && e.code == 'VOICE_DISABLED') return const VoiceError(VoiceFailure.disabled);
    if (e.status == 504 || e.code == 'VOICE_TIMEOUT') return const VoiceError(VoiceFailure.timeout);
    if (e.status == 503 || e.code == 'VOICE_PROVIDER_ERROR') return const VoiceError(VoiceFailure.providerError);
    if (e.status == 0) return const VoiceError(VoiceFailure.other);
    return const VoiceError(VoiceFailure.other);
  }
  if (e is TimeoutException) return const VoiceError(VoiceFailure.timeout);
  // SocketException, http ClientException (no network, DNS, connection reset).
  return const VoiceError(VoiceFailure.offline);
}

/// App-level voice state: is the feature on at the server (cached briefly), did the user agree to send voice notes,
/// and the one call that turns audio into drafts. Holds no audio and no transcript.
class VoiceService extends ChangeNotifier {
  VoiceService(this._api, {required this.permission, VoiceRecorder Function()? recorderFactory, this.store = const DiskVoiceStore(), DateTime Function()? clock})
      : recorderFactory = recorderFactory ?? RecordPackageRecorder.new,
        _clock = clock ?? DateTime.now;

  final FinanceApi _api;
  final VoiceRecorder Function() recorderFactory;
  final MicPermission permission;
  final VoiceStore store;
  final DateTime Function() _clock;

  static const okTtl = Duration(minutes: 10), failTtl = Duration(minutes: 1);

  VoiceStatus? status;
  DateTime? _checkedAt;
  Duration _ttl = okTtl;
  Future<void>? _inflight;

  /// True only when the server said enabled=true. A failed or missing answer hides the mic quietly.
  bool get available => status?.enabled == true;
  int get maxSeconds => status?.maxSeconds ?? kVoiceMaxSeconds;

  bool consent = false;

  /// Notes that could not be sent; set once at start-up (the queue itself sends through [parse]).
  VoiceQueue? queue;

  /// Reads the cached status again after [okTtl] / [failTtl]; concurrent calls share one request.
  Future<void> refresh({bool force = false}) {
    final at = _checkedAt;
    if (!force && at != null && _clock().difference(at) < _ttl) return Future.value();
    return _inflight ??= _fetch().whenComplete(() => _inflight = null);
  }

  Future<void> _fetch() async {
    VoiceStatus? s;
    var offline = false;
    try {
      s = await _api.voiceStatus();
      _remember(s);
    } catch (e) {
      s = null; // 401, 404 on an old server: no mic, no noise
      offline = e is! ApiException;
    }
    // No network: keep the last known answer (also across restarts), so a voice note can still be recorded and queued.
    if (s == null && offline) s = status ?? await _recalled();
    final was = available;
    status = s;
    _checkedAt = _clock();
    _ttl = s == null ? failTtl : okTtl;
    if (was != available) notifyListeners();
  }

  void _remember(VoiceStatus s) async {
    try {
      await (await SharedPreferences.getInstance()).setString(kVoiceStatusKey, '${s.enabled}|${s.maxSeconds}|${s.maxBytes}');
    } catch (_) {}
  }

  Future<VoiceStatus?> _recalled() async {
    try {
      final v = (await SharedPreferences.getInstance()).getString(kVoiceStatusKey)?.split('|');
      if (v == null || v.length != 3) return null;
      return VoiceStatus(enabled: v[0] == 'true', maxSeconds: int.parse(v[1]).clamp(10, 600), maxBytes: int.parse(v[2]));
    } catch (_) {
      return null;
    }
  }

  /// The server answered 503 VOICE_DISABLED mid-flow.
  void markDisabled() {
    status = const VoiceStatus(enabled: false);
    _checkedAt = _clock();
    _ttl = okTtl;
    notifyListeners();
  }

  /// Forget everything about the session (logout).
  void reset() {
    status = null;
    _checkedAt = null;
    consent = false;
    notifyListeners();
  }

  Future<bool> loadConsent() async {
    try {
      consent = (await SharedPreferences.getInstance()).getBool(kVoiceConsentKey) ?? false;
    } catch (_) {
      consent = false;
    }
    return consent;
  }

  Future<void> setConsent(bool v) async {
    consent = v;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(kVoiceConsentKey, v);
    } catch (_) {}
    notifyListeners();
  }

  /// One upload. [abort] completing cancels it. Throws [VoiceError].
  Future<VoiceResult> parse(List<int> audio, Map<String, dynamic> context, {Future<void>? abort}) async {
    try {
      return await _api.voiceParse(audio: audio, context: context, abort: abort);
    } on SocketException {
      throw const VoiceError(VoiceFailure.offline);
    } catch (e) {
      final m = mapVoiceError(e);
      if (m.kind == VoiceFailure.disabled) markDisabled();
      throw m;
    }
  }
}
