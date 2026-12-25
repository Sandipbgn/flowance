import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import '../sync/connectivity.dart';
import 'voice_files.dart';
import 'voice_models.dart';
import 'voice_note.dart';
import 'voice_service.dart';

const kVoiceQueueMax = 20; // notes waiting to be sent
const kVoiceMaxAttempts = 5;
const kVoiceAudioKeep = Duration(days: 7); // recording thrown away if it never got through
const kVoiceReviewWindow = Duration(hours: 24); // from "ready" until the drafts are saved automatically
const kVoiceRowKeep = Duration(days: 30); // saved/dismissed rows (history keeps the facts)

/// Voice notes that could not be uploaded when they were recorded (docs/decisions/phase6-voice-queue-history.md).
/// recorded -> queued -> processing -> ready (drafts stored, NOT transactions) -> saved | dismissed; failed after 5 tries.
/// One upload at a time. Triggers: app start, app resume, network regained, and [retry]. No background service.
class VoiceQueue extends ChangeNotifier with WidgetsBindingObserver {
  VoiceQueue({
    required this.repo,
    required this.store,
    required this.parse,
    required this.loadContext,
    required this.autoSave,
    this.canRun = _yes,
    this.onReady,
    ConnectivityHint? connectivity,
    DateTime Function()? clock,
  })  : _connectivity = connectivity,
        _clock = clock ?? DateTime.now;

  static bool _yes() => true;

  final VoiceNoteRepository repo;
  final VoiceStore store;
  final Future<VoiceResult> Function(List<int> audio, Map<String, dynamic> context) parse;

  /// The request context for a note: dates are relative to when it was RECORDED.
  final Future<Map<String, dynamic>> Function(DateTime recordedAt) loadContext;

  /// Saves the drafts that are safe to save without a review; returns the refs of the drafts it saved. The ONE place where
  /// the queue creates transactions (see voice_autosave.dart).
  final Future<List<String>> Function(VoiceNote note) autoSave;
  final bool Function() canRun; // signed in
  final void Function(VoiceNote note)? onReady;
  final ConnectivityHint? _connectivity;
  final DateTime Function() _clock;

  List<VoiceNote> notes = const [];
  int _seq = 0;
  bool _running = false, _again = false, _listening = false, _started = false;
  StreamSubscription<bool>? _net;

  Iterable<VoiceNote> get ready => notes.where((n) => n.status == VoiceNoteStatus.ready);
  Iterable<VoiceNote> get waiting => notes.where((n) => n.waiting);
  bool get isFull => waiting.length >= kVoiceQueueMax;

  Future<void> load() async {
    notes = await repo.all();
    notifyListeners();
  }

  /// App start / resume / sign-in: tidy up, save what is due, then send what is waiting.
  Future<void> activate() async {
    if (!canRun()) return;
    await load();
    await housekeeping(orphans: !_started); // only at app start: a recording may be in progress on a resume
    _started = true;
    await autoSaveDue();
    await processAll();
  }

  /// Starts listening for "network is back" and "app came back". Call once.
  void listen() {
    if (_listening) return;
    _listening = true;
    WidgetsBinding.instance.addObserver(this);
    _net = _connectivity?.onlineChanges.listen((online) {
      if (online) processAll();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) activate();
  }

  /// Keeps a recording for later. False when 20 are already waiting (nothing is stored).
  Future<bool> enqueue(List<int> bytes, {required DateTime recordedAt, required Duration duration}) async {
    await load();
    if (isFull) return false;
    final path = await store.put(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    await repo.put(VoiceNote(id: 'vn_${_clock().microsecondsSinceEpoch}_${_seq++}', path: path, recordedAt: recordedAt, durationMs: duration.inMilliseconds, expiresAt: recordedAt.add(kVoiceAudioKeep)));
    await load();
    unawaited(processAll());
    return true;
  }

  /// Sends the waiting notes one at a time, oldest first. One attempt per note per call; stops at the first failure that
  /// says "try later" (offline, busy server, rate limit), so a bad moment is not hammered.
  Future<void> processAll() async {
    if (!canRun()) return;
    if (_running) {
      _again = true; // a note was added while another was uploading: the loop below picks it up
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        await load();
        for (final n in notes.where((n) => n.status == VoiceNoteStatus.queued).toList()) {
          if (!await _process(n)) {
            _again = false;
            break;
          }
        }
      } while (_again);
    } finally {
      _running = false;
      await load();
    }
  }

  /// Returns false when the run should stop.
  Future<bool> _process(VoiceNote n) async {
    final path = n.path;
    final bytes = path == null ? null : await store.read(path);
    if (bytes == null || bytes.isEmpty) {
      await repo.put(n.copyWith(status: VoiceNoteStatus.failed, lastError: 'missing', clearPath: true));
      return true;
    }
    await repo.put(n.copyWith(status: VoiceNoteStatus.processing));
    notifyListeners();
    try {
      final ctx = await loadContext(n.recordedAt);
      final r = await parse(bytes, ctx);
      final now = _clock();
      final done = n.copyWith(status: VoiceNoteStatus.ready, readyAt: now, expiresAt: now.add(kVoiceReviewWindow), resultJson: jsonEncode(r.toJson()), clearPath: true, clearError: true);
      await repo.put(done);
      await store.delete(path); // the audio is not needed once the drafts exist
      await load();
      onReady?.call(done);
      return true;
    } catch (e) {
      final m = mapVoiceError(e);
      switch (m.kind) {
        case VoiceFailure.badAudio || VoiceFailure.tooLarge || VoiceFailure.badOutput || VoiceFailure.silent:
          await repo.put(n.copyWith(status: VoiceNoteStatus.failed, lastError: m.kind.name));
          return true; // this recording is the problem, not the moment: go on with the next
        case VoiceFailure.offline || VoiceFailure.rateLimited || VoiceFailure.busy || VoiceFailure.disabled:
          await repo.put(n.copyWith(status: VoiceNoteStatus.queued, lastError: m.kind.name)); // not the recording's fault: no attempt counted
        default:
          final attempts = n.attempts + 1;
          await repo.put(n.copyWith(status: attempts >= kVoiceMaxAttempts ? VoiceNoteStatus.failed : VoiceNoteStatus.queued, attempts: attempts, lastError: m.kind.name));
      }
      return false;
    }
  }

  /// "Retry" on a failed note.
  Future<void> retry(String id) async {
    final n = _find(id);
    if (n == null || n.path == null) return;
    await repo.put(n.copyWith(status: VoiceNoteStatus.queued, attempts: 0, clearError: true));
    await load();
    await processAll();
  }

  /// The user chose not to keep it (or it was saved by hand). Audio goes now, the row is purged later.
  Future<void> dismiss(String id) => _close(id, VoiceNoteStatus.dismissed);
  Future<void> markSaved(String id) => _close(id, VoiceNoteStatus.saved);

  Future<void> _close(String id, VoiceNoteStatus s) async {
    final n = _find(id);
    if (n == null) return;
    await store.delete(n.path);
    await repo.put(n.copyWith(status: s, clearPath: true, expiresAt: _clock().add(kVoiceRowKeep)));
    await load();
  }

  /// Some drafts were saved from the review screen: they must not be saved a second time later.
  Future<void> removeDrafts(String id, Set<String> refs) async {
    final n = _find(id);
    final r = n?.result;
    if (n == null || r == null) return;
    await _keepOnly(n, r, refs);
    await load();
  }

  Future<void> _keepOnly(VoiceNote n, VoiceResult r, Set<String> savedRefs) async {
    final left = [for (final d in r.drafts) if (!savedRefs.contains(d.ref)) d];
    if (left.isEmpty) return _close(n.id, VoiceNoteStatus.saved);
    final j = r.toJson()..['drafts'] = [for (final d in left) d.toJson()];
    await repo.put(n.copyWith(resultJson: jsonEncode(j)));
  }

  /// Ready notes whose 24 hours are over: the drafts that are safe go in, the rest wait for the user.
  Future<void> autoSaveDue() async {
    for (final n in ready.toList()) {
      final due = n.expiresAt;
      final r = n.result;
      if (due == null || r == null || due.isAfter(_clock())) continue;
      try {
        final saved = await autoSave(n);
        await _keepOnly(n, r, saved.toSet());
      } catch (_) {} // try again next time
    }
    await load();
  }

  /// Retention: recordings older than 7 days, finished rows older than 30 days, notes left "processing" by a kill, orphan files.
  Future<void> housekeeping({bool orphans = false}) async {
    final now = _clock();
    for (final n in await repo.all()) {
      final end = n.expiresAt;
      final expired = end != null && !end.isAfter(now);
      switch (n.status) {
        case VoiceNoteStatus.processing:
          await repo.put(n.copyWith(status: VoiceNoteStatus.queued));
        case VoiceNoteStatus.queued || VoiceNoteStatus.failed when expired:
          await store.delete(n.path);
          await repo.delete(n.id);
        case VoiceNoteStatus.saved || VoiceNoteStatus.dismissed when expired:
          await repo.delete(n.id);
        default:
      }
    }
    if (orphans) await _removeOrphans();
    await load();
  }

  Future<void> _removeOrphans() async {
    final keep = {for (final n in await repo.all()) if (n.path != null) n.path};
    for (final p in await store.paths()) {
      if (!keep.contains(p)) await store.delete(p);
    }
  }

  /// Logout: every note and recording goes.
  Future<void> wipe() async {
    for (final n in await repo.all()) {
      await store.delete(n.path);
    }
    await repo.clear();
    notes = const [];
    notifyListeners();
  }

  VoiceNote? _find(String id) => notes.where((n) => n.id == id).firstOrNull;

  @override
  void dispose() {
    _net?.cancel();
    if (_listening) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
