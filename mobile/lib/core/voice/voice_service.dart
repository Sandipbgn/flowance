import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/finance_api.dart';
import '../services/secure_http.dart' show ApiException;
import 'voice_files.dart' show VoiceStore, DiskVoiceStore;
import 'voice_models.dart';
import 'voice_recorder.dart';

const kVoiceConsentKey = 'voice_consent'; // bool; absent = never asked. Removed on logout with the other account caches.
const kVoiceMaxSeconds = 180;
const kVoiceMinSeconds = 1;

/// Why a voice request failed, in the words the screen needs.
enum VoiceFailure { offline, rateLimited, disabled, tooLarge, badAudio, providerError, timeout, other }

class VoiceError implements Exception {
  final VoiceFailure kind;
  final Duration? retryAfter;
  const VoiceError(this.kind, {this.retryAfter});

  bool get retryable => kind == VoiceFailure.offline || kind == VoiceFailure.rateLimited || kind == VoiceFailure.providerError || kind == VoiceFailure.timeout || kind == VoiceFailure.other;

  /// Plain language, never shows server text (it can contain anything).
  String get message => switch (kind) {
        VoiceFailure.offline => 'Voice notes need an internet connection. Your recording is not saved.',
        VoiceFailure.rateLimited => 'You have sent a lot of voice notes. Please wait a minute and try again.',
        VoiceFailure.disabled => 'Voice entry is not available right now.',
        VoiceFailure.tooLarge => 'That recording is too long to send. Please record a shorter note.',
        VoiceFailure.badAudio => 'We could not read that recording. Please try again.',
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

  /// Reads the cached status again after [okTtl] / [failTtl]; concurrent calls share one request.
  Future<void> refresh({bool force = false}) {
    final at = _checkedAt;
    if (!force && at != null && _clock().difference(at) < _ttl) return Future.value();
    return _inflight ??= _fetch().whenComplete(() => _inflight = null);
  }

  Future<void> _fetch() async {
    VoiceStatus? s;
    try {
      s = await _api.voiceStatus();
    } catch (_) {
      s = null; // offline, 401, 404 on an old server: no mic, no noise
    }
    final was = available;
    status = s;
    _checkedAt = _clock();
    _ttl = s == null ? failTtl : okTtl;
    if (was != available) notifyListeners();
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
