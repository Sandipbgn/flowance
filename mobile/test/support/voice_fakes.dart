import 'dart:async';
import 'dart:typed_data';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/voice/voice_files.dart';
import 'package:flowance/core/voice/voice_models.dart';
import 'package:flowance/core/voice/voice_note.dart';
import 'package:flowance/core/voice/voice_recorder.dart';
import 'package:flowance/core/voice/voice_service.dart';

class FakeMic implements MicPermission {
  MicAccess next;
  int requests = 0, settingsOpened = 0;
  FakeMic([this.next = MicAccess.granted]);
  @override
  Future<MicAccess> request() async {
    requests++;
    return next;
  }

  @override
  Future<bool> openSettings() async {
    settingsOpened++;
    return true;
  }
}

class FakeRecorder implements VoiceRecorder {
  final lvl = StreamController<double>.broadcast();
  final intr = StreamController<void>.broadcast();
  String? path;
  bool stopped = false, cancelled = false, disposed = false;
  Object? failStart;
  @override
  Stream<double> get level => lvl.stream;
  @override
  Stream<void> get interrupted => intr.stream;
  @override
  Future<void> start(String p) async {
    if (failStart != null) throw failStart!;
    path = p;
  }

  @override
  Future<String?> stop() async {
    stopped = true;
    return path;
  }

  @override
  Future<void> cancel() async => cancelled = true;
  @override
  Future<void> dispose() async => disposed = true;
}

/// Files that live only in a map: no disk, so widget tests (fake async) never wait on real I/O.
class MemStore implements VoiceStore {
  final files = <String, Uint8List>{};
  int _n = 0;
  @override
  Future<String> newPath() async {
    final p = 'mem/${_n++}.m4a';
    files[p] = Uint8List.fromList(List.filled(2048, 7));
    return p;
  }

  @override
  Future<Uint8List?> takeBytes(String path) async => files.remove(path);
  @override
  Future<void> delete(String? path) async => files.remove(path);
  @override
  Future<String> put(Uint8List bytes) async {
    final p = 'mem/${_n++}.wav';
    files[p] = bytes;
    return p;
  }

  @override
  Future<Uint8List?> read(String path) async => files[path];
  @override
  Future<List<String>> paths() async => files.keys.toList();
}

class MemVoiceNotes implements VoiceNoteRepository {
  final rows = <String, VoiceNote>{};
  @override
  Future<List<VoiceNote>> all() async => (rows.values.toList()..sort((a, b) => a.recordedAt.compareTo(b.recordedAt)));
  @override
  Future<void> put(VoiceNote n) async => rows[n.id] = n;
  @override
  Future<void> delete(String id) async => rows.remove(id);
  @override
  Future<void> clear() async => rows.clear();
}

class FakeVoiceApi extends FinanceApi {
  FakeVoiceApi() : super(ApiClient(AuthService()));
  VoiceStatus? status = const VoiceStatus(enabled: true);
  Object? statusError;
  int statusCalls = 0, parseCalls = 0;
  final uploads = <List<int>>[];
  final contexts = <Map<String, dynamic>>[];
  Completer<VoiceResult>? hold;
  Object? parseError;
  VoiceResult? answer;
  bool aborted = false;

  @override
  Future<VoiceStatus> voiceStatus() async {
    statusCalls++;
    if (statusError != null) throw statusError!;
    return status!;
  }

  @override
  Future<VoiceResult> voiceParse({required List<int> audio, required Map<String, dynamic> context, Future<void>? abort}) async {
    parseCalls++;
    uploads.add(audio);
    contexts.add(context);
    abort?.then((_) => aborted = true);
    if (parseError != null) throw parseError!;
    if (hold != null) return hold!.future;
    return answer ?? const VoiceResult(transcript: 'x');
  }
}

({VoiceService service, FakeVoiceApi api, FakeMic mic, MemStore store, List<FakeRecorder> recorders}) voiceRig({MicAccess access = MicAccess.granted, DateTime Function()? clock}) {
  final api = FakeVoiceApi();
  final mic = FakeMic(access);
  final store = MemStore();
  final recorders = <FakeRecorder>[];
  final service = VoiceService(api, permission: mic, store: store, clock: clock, recorderFactory: () {
    final r = FakeRecorder();
    recorders.add(r);
    return r;
  });
  return (service: service, api: api, mic: mic, store: store, recorders: recorders);
}

/// The owner's memo (docs/decisions/phase5-voice.md): lend 500, snacks 50 (same day), salary 10,000, rent 3,000 paid out of it.
Map<String, dynamic> goldenJson() => {
      'transcript': '१५ गते मैले ५०० रुपैयाँ साथीलाई देको थिएँ ... same १५ गते ५० रुपैयाँको खाजा',
      'languages': ['ne', 'en'],
      'warnings': <String>[],
      'drafts': [
        {'ref': 'd1', 'kind': 'expense', 'amount': 500, 'category': 'lend', 'date': '2026-11-30', 'dateText': '१५ गते', 'dateCalendar': 'BS', 'dateBs': '2083-08-15', 'note': 'Gave to a friend', 'confidence': 0.9, 'warnings': ['DATE_GUESSED']},
        {'ref': 'd2', 'kind': 'expense', 'amount': 50, 'category': 'snacks', 'date': '2026-11-30', 'dateText': 'same 15th', 'dateCalendar': 'BS', 'dateBs': '2083-08-15', 'note': 'Snacks', 'warnings': ['DATE_GUESSED']},
        {'ref': 'd3', 'kind': 'income', 'amount': 10000, 'category': 'salary', 'date': '2026-12-01', 'dateText': '१६ गते', 'dateCalendar': 'BS', 'dateBs': '2083-08-16', 'warnings': ['DATE_GUESSED']},
        {'ref': 'd4', 'kind': 'expense', 'amount': 3000, 'category': 'rent', 'date': '2026-12-02', 'dateText': '१७ गते', 'dateCalendar': 'BS', 'dateBs': '2083-08-17', 'note': 'Rent', 'warnings': ['DATE_GUESSED', 'FUNDED_BY_PREVIOUS']},
      ],
    };
