import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:typed_data';
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/core/sync/connectivity.dart';
import 'package:flowance/core/repositories/account_repository.dart';
import 'package:flowance/core/repositories/catalog_repository.dart';
import 'package:flowance/core/voice/voice_autosave.dart';
import 'package:flowance/core/voice/voice_context.dart';
import 'package:flowance/core/voice/voice_drafts.dart';
import 'package:flowance/core/voice/voice_models.dart';
import 'package:flowance/core/voice/voice_note.dart';
import 'package:flowance/core/voice/voice_queue.dart';
import 'package:flowance/core/voice/voice_service.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/screens/voice/voice_capture.dart';
import 'package:flowance/screens/voice/voice_inbox.dart';
import 'package:flowance/screens/voice/voice_review_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'support/fake_repos.dart';
import 'support/voice_fakes.dart';

final t0 = DateTime(2026, 12, 25, 18, 36);
final accs = [const Account(id: 'c', name: 'Cash', type: AccountType.cash), const Account(id: 'b', name: 'Bank')];

Map<String, dynamic> draft(String ref, {num amount = 100, String? category = 'food', String? date = '2026-12-24', List<String> warnings = const [], String kind = 'expense'}) =>
    {'ref': ref, 'kind': kind, 'amount': amount, 'category': category, 'date': date, 'warnings': warnings};

VoiceResult answer(List<Map<String, dynamic>> drafts) => VoiceResult.fromJson({'transcript': 'secret words', 'drafts': drafts});

class Rig {
  final repo = MemVoiceNotes();
  final store = MemStore();
  final calls = <Map<String, dynamic>>[];
  final saved = <String>[]; // refs the fake auto-save "saved"
  final ready = <VoiceNote>[];
  Object? error;
  VoiceResult reply = answer([draft('d1')]);
  var signedIn = true;
  var now = t0;
  Completer<void>? hold;
  late final VoiceQueue q;
  Rig() {
    q = VoiceQueue(
      repo: repo,
      store: store,
      canRun: () => signedIn,
      clock: () => now,
      onReady: ready.add,
      parse: (audio, ctx) async {
        calls.add(ctx);
        if (hold != null) await hold!.future;
        if (error != null) throw error!;
        return reply;
      },
      loadContext: (at) async => buildVoiceContext(now: at, currency: 'NPR', uiLanguage: 'en', categories: const [], accounts: const []),
      autoSave: (n) async => saved,
    );
  }

  Future<VoiceNote> record({DateTime? at}) async {
    expect(await q.enqueue(Uint8List(2000), recordedAt: at ?? now, duration: const Duration(seconds: 5)), isTrue);
    await pump();
    return (await repo.all()).last;
  }

  Future<void> pump() => Future<void>.delayed(Duration.zero);
  VoiceNote get only => repo.rows.values.single;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('queue state machine', () {
    test('online upload: queued -> ready; drafts are stored, audio is deleted, nothing is saved', () async {
      final r = Rig();
      await r.record();
      expect(r.only.status, VoiceNoteStatus.ready);
      expect(r.only.path, isNull);
      expect(r.store.files, isEmpty);
      expect(r.only.readyAt, t0);
      expect(r.only.expiresAt, t0.add(const Duration(hours: 24)));
      expect(r.only.result!.drafts.single.amount, 100);
      expect(r.ready.single.id, r.only.id);
    });

    test('offline: stays queued with the audio, no attempt is counted, the run stops', () async {
      final r = Rig()..signedIn = false;
      await r.record();
      await r.record(at: t0.add(const Duration(minutes: 1)));
      r.signedIn = true;
      r.error = const VoiceError(VoiceFailure.offline);
      await r.q.processAll();
      expect(r.calls.length, 1, reason: 'one attempt per run, the second note is not tried while the network is down');
      expect(r.repo.rows.values.every((n) => n.status == VoiceNoteStatus.queued && n.attempts == 0 && n.path != null), isTrue);
      expect(r.store.files.length, 2);
      r.error = null;
      await r.q.processAll();
      expect(r.repo.rows.values.every((n) => n.status == VoiceNoteStatus.ready), isTrue);
      expect(r.store.files, isEmpty);
    });

    test('server trouble counts attempts; the 5th failure makes it failed; Retry starts again', () async {
      final r = Rig()..error = const VoiceError(VoiceFailure.providerError);
      await r.record();
      for (var i = 0; i < 3; i++) {
        await r.q.processAll();
        expect(r.only.status, VoiceNoteStatus.queued);
      }
      expect(r.only.attempts, 4);
      await r.q.processAll();
      expect(r.only.status, VoiceNoteStatus.failed);
      expect(r.only.attempts, 5);
      expect(r.only.path, isNotNull, reason: 'the recording stays so Retry can work');
      await r.q.processAll();
      expect(r.calls.length, 5, reason: 'failed notes are not tried again by themselves');
      r.error = null;
      await r.q.retry(r.only.id);
      expect(r.only.status, VoiceNoteStatus.ready);
    });

    test('a recording the server cannot read fails at once and does not block the next one', () async {
      final r = Rig()..error = const VoiceError(VoiceFailure.badAudio);
      await r.record();
      r.error = null;
      await r.record(at: t0.add(const Duration(minutes: 1)));
      final rows = await r.repo.all();
      expect(rows.first.status, VoiceNoteStatus.failed);
      expect(rows.last.status, VoiceNoteStatus.ready);
    });

    test('one upload at a time; a note recorded during an upload is sent right after', () async {
      final r = Rig()..hold = Completer<void>();
      final a = r.q.enqueue(Uint8List(100), recordedAt: t0, duration: const Duration(seconds: 3));
      await a;
      await r.pump();
      await r.q.enqueue(Uint8List(100), recordedAt: t0.add(const Duration(minutes: 1)), duration: const Duration(seconds: 3));
      await r.pump();
      expect(r.calls.length, 1);
      r.hold!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(r.calls.length, 2);
      expect(r.repo.rows.values.every((n) => n.status == VoiceNoteStatus.ready), isTrue);
    });

    test('at most 20 waiting notes: the 21st is refused and not stored', () async {
      final r = Rig()..error = const VoiceError(VoiceFailure.offline);
      for (var i = 0; i < 20; i++) {
        await r.record(at: t0.add(Duration(minutes: i)));
      }
      expect(await r.q.enqueue(Uint8List(10), recordedAt: t0, duration: Duration.zero), isFalse);
      expect(r.repo.rows.length, 20);
      expect(r.store.files.length, 20);
    });

    test('nothing is sent while signed out', () async {
      final r = Rig()..signedIn = false;
      await r.record();
      expect(r.calls, isEmpty);
      expect(r.only.status, VoiceNoteStatus.queued);
    });

    test('connectivity regained triggers an upload', () async {
      final net = StreamController<bool>();
      final r = Rig()..error = const VoiceError(VoiceFailure.offline);
      final q = VoiceQueue(repo: r.repo, store: r.store, connectivity: _Net(net.stream), parse: (a, c) async => r.reply, loadContext: (_) async => {}, autoSave: (_) async => []);
      await r.record();
      q.listen();
      net.add(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(r.only.status, VoiceNoteStatus.ready);
      q.dispose();
      await net.close();
    });

    test('dismiss and save delete the audio at once; the row stays 30 days', () async {
      final r = Rig()..error = const VoiceError(VoiceFailure.offline);
      final n = await r.record();
      await r.q.dismiss(n.id);
      expect(r.only.status, VoiceNoteStatus.dismissed);
      expect(r.store.files, isEmpty);
      expect(r.only.expiresAt, t0.add(const Duration(days: 30)));
    });
  });

  group('date context', () {
    test('"today" in the request is the day it was recorded, in the phone\'s offset at that time', () async {
      final r = Rig();
      await r.record(at: DateTime(2026, 12, 20, 23, 50));
      r.now = DateTime(2026, 12, 25, 9);
      expect(r.calls.single['today'], '2026-12-20');
      expect(r.calls.single['tzOffsetMinutes'], DateTime(2026, 12, 20, 23, 50).timeZoneOffset.inMinutes);
    });

    test('a draft with no date falls back to the recording day, and nothing after it is allowed', () {
      final items = buildReviewItems(answer([draft('a', date: null), draft('b', date: '2026-12-30')]),
          accounts: accs, expenseCategories: ['food'], incomeCategories: [], lastUsedAccountId: null, today: DateTime(2026, 12, 20));
      expect(items[0].date, DateTime(2026, 12, 20));
      expect(items[1].date, DateTime(2026, 12, 20));
    });
  });

  group('retention', () {
    test('audio older than 7 days is thrown away with its row; a younger one is kept', () async {
      final r = Rig()..error = const VoiceError(VoiceFailure.offline);
      await r.record(at: t0);
      await r.record(at: t0.add(const Duration(days: 3)));
      r.now = t0.add(const Duration(days: 8)); // first one is 8 days old, second 5
      await r.q.housekeeping();
      expect(r.repo.rows.length, 1);
      expect(r.store.files.length, 1);
    });

    test('failed notes are cleaned after 7 days too; saved/dismissed rows after 30', () async {
      final r = Rig()..error = const VoiceError(VoiceFailure.badAudio);
      await r.record();
      final ok = Rig();
      await ok.record();
      await ok.q.markSaved(ok.only.id);
      r.now = t0.add(const Duration(days: 8));
      await r.q.housekeeping();
      expect(r.repo.rows, isEmpty);
      ok.now = t0.add(const Duration(days: 29));
      await ok.q.housekeeping();
      expect(ok.repo.rows.length, 1);
      ok.now = t0.add(const Duration(days: 31));
      await ok.q.housekeeping();
      expect(ok.repo.rows, isEmpty);
    });

    test('a note left "processing" by a kill is queued again; orphan files go at app start only', () async {
      final r = Rig()..error = const VoiceError(VoiceFailure.offline);
      final n = await r.record();
      await r.repo.put(n.copyWith(status: VoiceNoteStatus.processing));
      r.store.files['mem/orphan.wav'] = Uint8List(5);
      await r.q.housekeeping();
      expect(r.only.status, VoiceNoteStatus.queued);
      expect(r.store.files.containsKey('mem/orphan.wav'), isTrue);
      await r.q.housekeeping(orphans: true);
      expect(r.store.files.keys, [n.path]);
    });

    test('logout wipe removes every row and file', () async {
      final r = Rig()..error = const VoiceError(VoiceFailure.offline);
      await r.record();
      await r.q.wipe();
      expect(r.repo.rows, isEmpty);
      expect(r.store.files, isEmpty);
    });
  });

  group('auto-save after 24 hours', () {
    test('not before the review window ends; then it saves, and a fully saved note is closed', () async {
      final r = Rig();
      await r.record();
      r.saved.add('d1');
      r.now = t0.add(const Duration(hours: 23, minutes: 59));
      await r.q.autoSaveDue();
      expect(r.only.status, VoiceNoteStatus.ready);
      r.now = t0.add(const Duration(hours: 24, minutes: 1));
      await r.q.autoSaveDue();
      expect(r.only.status, VoiceNoteStatus.saved);
    });

    test('the window counts from "ready", not from the recording', () async {
      final r = Rig();
      r.now = t0.add(const Duration(days: 3)); // processed 3 days after recording
      await r.record(at: t0);
      r.saved.add('d1');
      r.now = r.now.add(const Duration(hours: 2));
      await r.q.autoSaveDue();
      expect(r.only.status, VoiceNoteStatus.ready);
    });

    test('drafts that were not auto-saved stay in the inbox; the saved ones are not saved twice', () async {
      final r = Rig()..reply = answer([draft('d1'), draft('d2', warnings: ['AMOUNT_UNCLEAR'])]);
      await r.record();
      r.saved.add('d1');
      r.now = t0.add(const Duration(hours: 25));
      await r.q.autoSaveDue();
      expect(r.only.status, VoiceNoteStatus.ready);
      expect(r.only.result!.drafts.map((d) => d.ref), ['d2']);
    });

    test('a partial save from the review screen removes those drafts; the last one closes the note', () async {
      final r = Rig()..reply = answer([draft('d1'), draft('d2')]);
      final n = await r.record();
      await r.q.removeDrafts(n.id, {'d1'});
      expect(r.only.result!.drafts.map((d) => d.ref), ['d2']);
      await r.q.removeDrafts(n.id, {'d2'});
      expect(r.only.status, VoiceNoteStatus.saved);
    });

    test('rule: valid amount+kind are saved, missing category -> Other, AMOUNT_UNCLEAR / no date / bad transfer stay', () {
      final items = buildReviewItems(
        answer([
          draft('ok'),
          draft('nocat', category: null),
          draft('unclear', amount: 0, warnings: ['AMOUNT_UNCLEAR']),
          draft('model-unsure', warnings: ['AMOUNT_UNCLEAR']),
          draft('nodate', date: null),
          draft('income', kind: 'income', category: 'salary'),
          {'ref': 'tr', 'kind': 'transfer', 'amount': 5, 'date': '2026-12-24', 'account': 'Cash'}, // no "to" account
        ]),
        accounts: accs,
        expenseCategories: ['food'],
        incomeCategories: ['salary'],
        lastUsedAccountId: null,
        today: DateTime(2026, 12, 25),
      );
      expect(selectAutoSaveItems(items), 3);
      final by = {for (final i in items) i.id: i};
      expect(by['ok']!.checked && by['income']!.checked && by['nocat']!.checked, isTrue);
      expect(by['nocat']!.category, 'Other');
      expect([by['unclear']!, by['model-unsure']!, by['nodate']!, by['tr']!].any((i) => i.checked), isFalse);
    });

    test('autoSaveVoiceNote writes through the repositories (one call site) and reports the saved refs', () async {
      final exp = FakeExpenses(), inc = FakeIncomes(), tr = FakeTransfers();
      final note = VoiceNote(
        id: 'n',
        recordedAt: t0,
        status: VoiceNoteStatus.ready,
        resultJson: jsonEncode(answer([draft('a', amount: 40), draft('b', category: null, amount: 7), draft('c', amount: 0, warnings: ['AMOUNT_UNCLEAR'])]).toJson()),
      );
      final saved = await autoSaveVoiceNote(note, accounts: FakeAccounts(accs), categories: FakeCategories(['food']), expenses: exp, incomes: inc, transfers: tr);
      expect(saved, ['a', 'b']);
      expect(exp.created.map((e) => e.amount), [40, 7]);
      expect(exp.created.map((e) => e.date), [DateTime(2026, 12, 24), DateTime(2026, 12, 24)]);
      expect(exp.created.last.customCategory ?? exp.created.last.category.name, anyOf('Other', 'other'));
    });
  });

  group('storage', () {
    test('rows round-trip and the JSON of a result survives', () async {
      final n = VoiceNote(id: 'x', path: 'p', recordedAt: t0, durationMs: 5000, status: VoiceNoteStatus.ready, readyAt: t0, expiresAt: t0.add(const Duration(hours: 24)), resultJson: jsonEncode(answer([draft('d1')]).toJson()));
      final back = VoiceNote.fromRow(n.toRow())!;
      expect(back.recordedAt, t0);
      expect(back.expiresAt, n.expiresAt);
      expect(back.status, VoiceNoteStatus.ready);
      expect(back.result!.drafts.single.date, DateTime(2026, 12, 24));
    });

    test('DB v9: a fresh database and an upgrade from v8 both get voice_notes; the sqlite repository works', () async {
      Future<Database> open(int v, {OnDatabaseCreateFn? create, OnDatabaseVersionChangeFn? up}) =>
          databaseFactoryFfi.openDatabase(inMemoryDatabasePath, options: OpenDatabaseOptions(version: v, onCreate: create, onUpgrade: up, singleInstance: false));
      final fresh = await open(DBProvider.schemaVersion, create: DBProvider.onCreate);
      expect((await fresh.rawQuery("select name from sqlite_master where name='voice_notes'")).length, 1);
      await fresh.close();

      final old = await open(8, create: (db, v) async {
        await DBProvider.onCreate(db, 8);
        await db.execute('DROP TABLE voice_notes');
      });
      expect((await old.rawQuery("select name from sqlite_master where name='voice_notes'")), isEmpty);
      await DBProvider.onUpgrade(old, 8, DBProvider.schemaVersion);
      expect((await old.rawQuery("select name from sqlite_master where name='voice_notes'")).length, 1);
      await old.close();

      DBProvider.opener = () => open(DBProvider.schemaVersion, create: DBProvider.onCreate);
      await DBProvider().close();
      final repo = LocalVoiceNoteRepository();
      await repo.put(VoiceNote(id: 'a', path: 'p', recordedAt: t0));
      await repo.put(VoiceNote(id: 'a', path: 'p', recordedAt: t0, status: VoiceNoteStatus.failed));
      final all = await repo.all();
      expect(all.single.status, VoiceNoteStatus.failed);
      await repo.delete('a');
      expect(await repo.all(), isEmpty);
      await DBProvider().close();
      DBProvider.opener = null;
    });
  });

  group('recorder flow', () {
    test('offline failure keeps the recording and ends in "queued" instead of discarding', () async {
      final rig = voiceRig();
      rig.service.status = const VoiceStatus(enabled: true);
      final r = Rig();
      rig.service.queue = r.q;
      rig.api.parseError = const VoiceError(VoiceFailure.offline);
      final c = VoiceCaptureController(service: rig.service, loadContext: () async => {}, tick: const Duration(milliseconds: 500));
      await c.begin();
      c.elapsed = const Duration(seconds: 4);
      await c.stop();
      expect(c.stage, CaptureStage.queued);
      expect(r.repo.rows.length, 1);
      expect(r.store.files.length, 1);
      c.dispose();
    });

    test('a non-retryable failure is not queued', () async {
      final rig = voiceRig();
      rig.service.status = const VoiceStatus(enabled: true);
      final r = Rig();
      rig.service.queue = r.q;
      rig.api.parseError = ApiException(400, 'x', code: 'VOICE_BAD_AUDIO');
      final c = VoiceCaptureController(service: rig.service, loadContext: () async => {}, tick: const Duration(milliseconds: 500));
      await c.begin();
      c.elapsed = const Duration(seconds: 4);
      await c.stop();
      expect(c.stage, CaptureStage.error);
      expect(r.repo.rows, isEmpty);
      c.dispose();
    });

    test('with 20 waiting, the user is told instead of silently dropping the recording', () async {
      final rig = voiceRig();
      final r = Rig()..error = const VoiceError(VoiceFailure.offline);
      for (var i = 0; i < 20; i++) {
        await r.record(at: t0.add(Duration(minutes: i)));
      }
      rig.service.queue = r.q;
      rig.api.parseError = const VoiceError(VoiceFailure.offline);
      final c = VoiceCaptureController(service: rig.service, loadContext: () async => {}, tick: const Duration(milliseconds: 500));
      await c.begin();
      c.elapsed = const Duration(seconds: 4);
      await c.stop();
      expect(c.stage, CaptureStage.error);
      expect(c.error!.kind, VoiceFailure.queueFull);
      c.dispose();
    });
  });

  group('mic while offline', () {
    test('the last known "voice is on" answer survives a restart, so a note can be recorded with no network', () async {
      final rig = voiceRig();
      await rig.service.refresh(force: true);
      expect(rig.service.available, isTrue);
      final restarted = voiceRig(); // new process: nothing in memory, the phone has no network
      restarted.api.statusError = const SocketException('no network');
      await restarted.service.refresh(force: true);
      expect(restarted.service.available, isTrue);
      final rejected = voiceRig()..api.statusError = ApiException(404, 'x');
      await rejected.service.refresh(force: true);
      expect(rejected.service.available, isFalse, reason: 'an old server (404) still hides the mic');
    });
  });

  group('banner and offline header', () {
    testWidgets('banner: time, entry count and when it is saved', (t) async {
      await t.runAsync(() async {});
      final r = Rig()..reply = answer([draft('d1'), draft('d2')]);
      await t.runAsync(() async {
        r.now = DateTime.now();
        await r.record();
      });
      await t.pumpWidget(ChangeNotifierProvider<VoiceQueue>.value(value: r.q, child: const MaterialApp(home: Scaffold(body: VoiceInboxBanner()))));
      final text = (t.widget<Text>(find.descendant(of: find.byKey(const ValueKey('voice_banner')), matching: find.byType(Text)).first)).data!;
      expect(text, startsWith('Voice note from '));
      expect(text, contains('is ready to review (2 entries). It will be saved automatically tomorrow at '));
    });

    testWidgets('banner is hidden with nothing waiting; a single entry says "entry"', (t) async {
      final r = Rig();
      await t.pumpWidget(ChangeNotifierProvider<VoiceQueue>.value(value: r.q, child: const MaterialApp(home: Scaffold(body: VoiceInboxBanner()))));
      expect(find.byKey(const ValueKey('voice_banner')), findsNothing);
      final n = DateTime(2026, 12, 25, 18, 36);
      expect(bannerText(VoiceNote(id: 'a', recordedAt: n, status: VoiceNoteStatus.ready, expiresAt: n.add(const Duration(hours: 24)), resultJson: jsonEncode(answer([draft('d1')]).toJson())), n),
          'Voice note from 6:36 pm is ready to review (1 entry). It will be saved automatically tomorrow at 6:36 pm.');
    });

    test('when text', () {
      final now = DateTime(2026, 12, 25, 10);
      expect(whenSaved(DateTime(2026, 12, 25, 20), now), 'today at 8:00 pm');
      expect(whenSaved(DateTime(2026, 12, 28, 8, 5), now), 'on 28 Dec at 8:05 am');
      expect(whenSaved(DateTime(2026, 12, 25, 9), now), 'soon');
    });

    testWidgets('review screen shows "You recorded this on <date, time> while offline." only for queued notes', (t) async {
      Future<void> open(DateTime? at) async {
        FlutterSecureStorage.setMockInitialValues({});
        await t.pumpWidget(MultiProvider(
          providers: [
            Provider<AccountRepository>.value(value: FakeAccounts(accs)),
            Provider<CategoryRepository>.value(value: FakeCategories(['food'])),
            ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
            Provider.value(value: FakeExpenses()),
            Provider.value(value: FakeIncomes()),
            Provider.value(value: FakeTransfers()),
          ],
          child: MaterialApp(home: VoiceReviewScreen(result: answer([draft('d1')]), recordedAt: at)),
        ));
        await t.pump();
        await t.pump();
      }

      await open(DateTime(2026, 12, 25, 18, 36));
      expect(find.text('You recorded this on 25 Dec, 6:36 pm while offline.'), findsOneWidget);
      await open(null);
      expect(find.byKey(const ValueKey('offline_header')), findsNothing);
    });
  });
}

class _Net implements ConnectivityHint {
  final Stream<bool> s;
  _Net(this.s);
  @override
  Stream<bool> get onlineChanges => s;
}
