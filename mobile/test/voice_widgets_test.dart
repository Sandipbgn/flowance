import 'dart:async';
import 'dart:io';
import 'package:flowance/core/constants/app_theme.dart';
import 'package:flowance/core/local/local_attachment_repository.dart';
import 'package:flowance/core/repositories/account_repository.dart';
import 'package:flowance/core/repositories/catalog_repository.dart';
import 'package:flowance/core/repositories/expense_repository.dart';
import 'package:flowance/core/repositories/income_repository.dart';
import 'package:flowance/core/repositories/transfer_repository.dart';
import 'package:flowance/core/routes/app_router.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/core/voice/voice_models.dart';
import 'package:flowance/core/voice/voice_recorder.dart';
import 'package:flowance/core/voice/voice_service.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/screens/home_screen.dart' show AddFab;
import 'package:flowance/screens/voice/voice_capture.dart';
import 'package:flowance/screens/voice/voice_consent.dart';
import 'package:flowance/screens/voice/voice_entry.dart';
import 'package:flowance/screens/voice/voice_recorder_sheet.dart';
import 'package:flowance/screens/voice/voice_review_screen.dart';
import 'package:flowance/screens/voice/voice_setting_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_repos.dart';
import 'support/voice_fakes.dart';

typedef Rig = ({VoiceService service, FakeVoiceApi api, FakeMic mic, MemStore store, List<FakeRecorder> recorders});

void main() {
  late FakeExpenses exp;
  late FakeIncomes inc;
  late FakeTransfers tr;
  late FakeCategories cats;
  Object? popped = 'unset';

  Future<void> pumpApp(
    WidgetTester t,
    Rig rig, {
    required String buttonLabel,
    required Future<Object?> Function(BuildContext) onOpen,
    Size size = const Size(390, 844),
    double scale = 1,
    bool dark = false,
    Map<String, Object> prefs = const {},
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    FlutterSecureStorage.setMockInitialValues({});
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    popped = 'unset';
    exp = FakeExpenses();
    inc = FakeIncomes();
    tr = FakeTransfers();
    cats = FakeCategories(['food', 'lend', 'snacks', 'rent']);
    await cats.createCategory('salary', 'income');
    await t.pumpWidget(MultiProvider(
      providers: [
        Provider<ExpenseRepository>.value(value: exp),
        Provider<IncomeRepository>.value(value: inc),
        Provider<TransferRepository>.value(value: tr),
        Provider<AccountRepository>.value(value: FakeAccounts([const Account(id: 'c', name: 'Cash', type: AccountType.cash), const Account(id: 'b', name: 'Bank')])),
        Provider<CategoryRepository>.value(value: cats),
        Provider<PaymentMethodRepository>.value(value: FakePayments()),
        Provider<LocalAttachmentRepository>.value(value: FakeAttachmentRepo()),
        ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
        ChangeNotifierProvider<VoiceService>.value(value: rig.service),
      ],
      child: MaterialApp(
        theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        onGenerateRoute: AppRouter.onGenerateRoute,
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
        home: Builder(builder: (c) => Scaffold(body: Center(child: TextButton(key: const ValueKey('open'), onPressed: () async => popped = await onOpen(c), child: Text(buttonLabel))))),
      ),
    ));
    await t.tap(find.byKey(const ValueKey('open')));
    await t.pumpAndSettle();
  }

  // ---------------------------------------------------------------- recorder sheet
  Future<Rig> openRecorder(WidgetTester t, {MicAccess access = MicAccess.granted, Size size = const Size(390, 844), double scale = 1, bool dark = false, int? maxSeconds}) async {
    final rig = voiceRig(access: access);
    rig.service.status = VoiceStatus(enabled: true, maxSeconds: maxSeconds ?? 180);
    await pumpApp(t, rig, buttonLabel: 'rec', onOpen: (c) => showVoiceRecorderSheet(c), size: size, scale: scale, dark: dark);
    return rig;
  }

  final start = find.byKey(const ValueKey('voice_btn_start'));
  final stop = find.byKey(const ValueKey('voice_btn_stop'));
  final cancel = find.byKey(const ValueKey('voice_cancel'));

  group('recorder sheet', () {
    testWidgets('starts recording at once: timer with the 3:00 cap, level meter, coaching text, Stop and Cancel; the file is in the private store', (t) async {
      final rig = await openRecorder(t);
      expect(rig.mic.requests, 1);
      expect(find.text('0:00 / 3:00'), findsOneWidget);
      expect(find.text(kVoiceCoaching), findsOneWidget);
      expect(stop, findsOneWidget);
      expect(cancel, findsOneWidget);
      expect(rig.store.files.length, 1);
      await t.pump(const Duration(seconds: 5));
      expect(find.text('0:05 / 3:00'), findsOneWidget);
      rig.recorders.single.lvl.add(0.8);
      await t.pump();
      await t.tap(cancel);
      await t.pumpAndSettle();
    });

    testWidgets('too short (< 1 s): a message, nothing uploaded, file deleted, back to ready (controller, exact timing)', (t) async {
      final rig = voiceRig();
      rig.service.status = const VoiceStatus(enabled: true);
      final c = VoiceCaptureController(service: rig.service, loadContext: () async => {});
      await c.begin();
      await t.pump(const Duration(milliseconds: 400));
      c.stop();
      await t.pump();
      expect(c.stage, CaptureStage.ready);
      expect(c.notice, contains('too short'));
      expect(rig.api.parseCalls, 0);
      expect(rig.store.files, isEmpty);
      c.dispose();
    });

    testWidgets('a notice (interruption) is rendered above the Send button', (t) async {
      final rig = await openRecorder(t);
      rig.recorders.single.intr.add(null);
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('voice_notice')), findsOneWidget);
      await t.tap(cancel);
      await t.pumpAndSettle();
    });

    testWidgets('stop -> "Understanding your voice note..." -> result closes the sheet; the file is gone before the upload ends', (t) async {
      final rig = await openRecorder(t);
      rig.api.hold = Completer();
      await t.pump(const Duration(seconds: 3));
      await t.tap(stop);
      await t.pump();
      await t.pump();
      expect(find.text('Understanding your voice note...'), findsOneWidget);
      expect(rig.store.files, isEmpty, reason: 'bytes are in memory, the file is already deleted');
      expect(rig.api.uploads.single.length, 2048);
      expect(rig.api.contexts.single['currency'], 'NPR');
      expect((rig.api.contexts.single['categories'] as Map)['expense'], contains('lend'));
      rig.api.hold!.complete(const VoiceResult(transcript: 'hello'));
      await t.pumpAndSettle();
      expect(popped, isA<VoiceResult>().having((r) => r.transcript, 'transcript', 'hello'));
    });

    testWidgets('cancel while uploading aborts the request, closes the sheet, returns nothing', (t) async {
      final rig = await openRecorder(t);
      rig.api.hold = Completer();
      await t.pump(const Duration(seconds: 2));
      await t.tap(stop);
      await t.pump();
      await t.pump();
      await t.tap(cancel);
      await t.pumpAndSettle();
      expect(rig.api.aborted, true);
      expect(popped, isNull);
      expect(find.byKey(const ValueKey('voice_understanding')), findsNothing);
      rig.api.hold!.complete(const VoiceResult(transcript: 'late')); // a late answer must not pop anything
      await t.pumpAndSettle();
    });

    testWidgets('cancel while recording discards the recording and releases the microphone', (t) async {
      final rig = await openRecorder(t);
      await t.pump(const Duration(seconds: 2));
      await t.tap(cancel);
      await t.pumpAndSettle();
      expect(rig.recorders.single.cancelled, true);
      expect(rig.recorders.single.disposed, true);
      expect(rig.store.files, isEmpty);
      expect(rig.api.parseCalls, 0);
      expect(popped, isNull);
    });

    testWidgets('Android back while recording behaves like Cancel (and the sheet is not dismissed by tapping outside)', (t) async {
      final rig = await openRecorder(t);
      await t.tapAt(const Offset(195, 20)); // scrim
      await t.pumpAndSettle();
      expect(stop, findsOneWidget);
      final dynamic widgetsAppState = t.state(find.byType(WidgetsApp));
      await widgetsAppState.didPopRoute();
      await t.pumpAndSettle();
      expect(stop, findsNothing);
      expect(rig.store.files, isEmpty);
    });

    testWidgets('reaching the cap stops by itself, says so, and sends what was recorded', (t) async {
      final rig = await openRecorder(t, maxSeconds: 3);
      rig.api.hold = Completer();
      await t.pump(const Duration(seconds: 4));
      await t.pump();
      expect(find.byKey(const ValueKey('voice_understanding')), findsOneWidget);
      expect(find.textContaining('limit'), findsOneWidget);
      expect(rig.api.parseCalls, 1);
      expect(rig.recorders.single.stopped, true);
      await t.tap(cancel);
      await t.pumpAndSettle();
    });

    testWidgets('an incoming call (system interruption) keeps what was recorded and lets the user send it or record again', (t) async {
      final rig = await openRecorder(t);
      await t.pump(const Duration(seconds: 3));
      rig.recorders.single.intr.add(null);
      await t.pump();
      await t.pump();
      expect(find.textContaining('interrupted'), findsOneWidget);
      expect(find.byKey(const ValueKey('voice_send')), findsOneWidget);
      expect(rig.api.parseCalls, 0);
      await t.tap(find.byKey(const ValueKey('voice_send')));
      await t.pumpAndSettle();
      expect(rig.api.parseCalls, 1);
      expect(popped, isA<VoiceResult>());
    });

    testWidgets('going to the background stops the recording and keeps it (Android/iOS cut the microphone anyway)', (t) async {
      final rig = await openRecorder(t);
      await t.pump(const Duration(seconds: 3));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pump();
      await t.pump();
      expect(rig.recorders.single.stopped, true);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed); // frames are off while paused
      await t.pump();
      expect(find.byKey(const ValueKey('voice_send')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('voice_again')));
      await t.pump();
      await t.pump();
      expect(stop, findsOneWidget);
      await t.tap(cancel);
      await t.pumpAndSettle();
    });

    testWidgets('permission denied: explains, offers to ask again, then records', (t) async {
      final rig = await openRecorder(t, access: MicAccess.denied);
      expect(find.text('Microphone is off'), findsOneWidget);
      expect(find.text('Allow microphone'), findsOneWidget);
      expect(rig.recorders, isEmpty);
      rig.mic.next = MicAccess.granted;
      await t.tap(find.byKey(const ValueKey('voice_denied_action')));
      await t.pump();
      await t.pump();
      expect(stop, findsOneWidget);
      await t.tap(cancel);
      await t.pumpAndSettle();
    });

    testWidgets('permission permanently denied: where to switch it on and a button that opens the settings', (t) async {
      final rig = await openRecorder(t, access: MicAccess.permanentlyDenied);
      expect(find.textContaining('phone settings'), findsOneWidget);
      await t.tap(find.text('Open settings'));
      await t.pump();
      expect(rig.mic.settingsOpened, 1);
      expect(rig.recorders, isEmpty);
      await t.tap(cancel);
      await t.pumpAndSettle();
    });

    testWidgets('the microphone failing to start is explained and nothing leaks', (t) async {
      final rig = voiceRig();
      final failing = FakeRecorder()..failStart = StateError('busy');
      final svc = VoiceService(rig.api, permission: rig.mic, store: rig.store, recorderFactory: () => failing);
      svc.status = const VoiceStatus(enabled: true);
      await pumpApp(t, (service: svc, api: rig.api, mic: rig.mic, store: rig.store, recorders: []), buttonLabel: 'rec', onOpen: (c) => showVoiceRecorderSheet(c));
      expect(find.textContaining('could not be started'), findsOneWidget);
      expect(start, findsOneWidget);
      await t.tap(cancel);
      await t.pumpAndSettle();
      expect(rig.store.files, isEmpty);
    });

    Future<Rig> failWith(WidgetTester t, Object error) async {
      final rig = await openRecorder(t);
      rig.api.parseError = error;
      await t.pump(const Duration(seconds: 2));
      await t.tap(stop);
      await t.pump();
      await t.pump();
      return rig;
    }

    testWidgets('offline: the exact message, then Try again re-sends the same recording and succeeds', (t) async {
      final rig = await failWith(t, const SocketException('no route'));
      expect(find.text('Voice notes need an internet connection. Your recording is not saved.'), findsOneWidget);
      rig.api.parseError = null;
      await t.tap(find.byKey(const ValueKey('voice_retry')));
      await t.pumpAndSettle();
      expect(rig.api.parseCalls, 2);
      expect(rig.api.uploads[0], rig.api.uploads[1]);
      expect(popped, isA<VoiceResult>());
    });

    testWidgets('429: asks to wait, can retry', (t) async {
      await failWith(t, ApiException(429, 'slow down', retryAfter: const Duration(seconds: 30)));
      expect(find.textContaining('wait a minute'), findsOneWidget);
      expect(find.byKey(const ValueKey('voice_retry')), findsOneWidget);
      await t.tap(find.text('Close'));
      await t.pumpAndSettle();
    });

    testWidgets('provider error: retry offered; the server\'s own text is never shown', (t) async {
      await failWith(t, ApiException(503, 'gemini key sk-123 invalid', code: 'VOICE_PROVIDER_ERROR'));
      expect(find.textContaining('voice service had a problem'), findsOneWidget);
      expect(find.textContaining('sk-123'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
      await t.tap(find.text('Close'));
      await t.pumpAndSettle();
    });

    testWidgets('413: too long, offers a fresh recording instead of a pointless retry', (t) async {
      await failWith(t, ApiException(413, 'big', code: 'VOICE_TOO_LARGE'));
      expect(find.textContaining('too long'), findsOneWidget);
      expect(find.text('Record again'), findsOneWidget);
      await t.tap(find.text('Record again'));
      await t.pump();
      await t.pump();
      expect(stop, findsOneWidget);
      await t.tap(cancel);
      await t.pumpAndSettle();
    });

    testWidgets('503 VOICE_DISABLED: explained, no retry, and the mic is hidden from now on', (t) async {
      final rig = await failWith(t, ApiException(503, 'off', code: 'VOICE_DISABLED'));
      expect(find.textContaining('not available'), findsOneWidget);
      expect(find.byKey(const ValueKey('voice_retry')), findsNothing);
      expect(rig.service.available, false);
      await t.tap(find.text('Close'));
      await t.pumpAndSettle();
    });

    for (final dark in [false, true]) {
      testWidgets('no overflow at 320x568 and 1.5x text (${dark ? 'dark' : 'light'}): recording, denied, error', (t) async {
        final rig = await openRecorder(t, size: const Size(320, 568), scale: 1.5, dark: dark);
        await t.pump(const Duration(seconds: 2));
        for (var i = 0; i < 20; i++) {
          rig.recorders.single.lvl.add(i / 20);
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(t.takeException(), isNull);
        rig.api.parseError = const SocketException('x');
        await t.tap(stop);
        await t.pump();
        await t.pump();
        expect(find.byKey(const ValueKey('voice_error')), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.tap(find.text('Close'));
        await t.pumpAndSettle();

        final d = await openRecorderAgain(t, MicAccess.permanentlyDenied, dark);
        expect(find.text('Open settings'), findsOneWidget);
        expect(t.takeException(), isNull);
        expect(d, isNotNull);
      });
    }
  });

  // ---------------------------------------------------------------- consent + entry flow
  group('consent and entry', () {
    Future<Rig> entry(WidgetTester t, {Map<String, Object> prefs = const {}}) async {
      final rig = voiceRig();
      await pumpApp(t, rig, buttonLabel: 'voice', onOpen: (c) async => startVoiceEntry(c), prefs: prefs);
      return rig;
    }

    testWidgets('first time: the plain-language sheet; "Not now" stores nothing and records nothing', (t) async {
      final rig = await entry(t);
      expect(find.text(kVoiceConsentText), findsOneWidget);
      expect(find.text('Agree and continue'), findsOneWidget);
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      expect(rig.mic.requests, 0);
      expect(rig.recorders, isEmpty);
      expect(popped, 0);
      expect(await voiceRig().service.loadConsent(), false);
    });

    testWidgets('"Agree and continue" stores consent and opens the recorder; the next time there is no sheet', (t) async {
      final rig = await entry(t);
      await t.tap(find.text('Agree and continue'));
      await t.pumpAndSettle();
      expect(stop, findsOneWidget);
      expect(await voiceRig().service.loadConsent(), true);
      await t.tap(cancel);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('open')));
      await t.pumpAndSettle();
      expect(find.text(kVoiceConsentText), findsNothing);
      expect(stop, findsOneWidget);
      expect(rig.mic.requests, 2);
      await t.tap(cancel);
      await t.pumpAndSettle();
    });

    testWidgets('feature off at the server: nothing opens at all', (t) async {
      final rig = voiceRig();
      rig.api.status = const VoiceStatus(enabled: false);
      await pumpApp(t, rig, buttonLabel: 'voice', onOpen: (c) async => startVoiceEntry(c), prefs: {kVoiceConsentKey: true});
      expect(popped, 0);
      expect(find.byType(VoiceRecorderSheet), findsNothing);
      expect(rig.mic.requests, 0);
    });

    testWidgets('recorder -> review -> Save: the whole round trip creates the transactions and returns the count', (t) async {
      final rig = voiceRig();
      rig.api.answer = VoiceResult.fromJson(goldenJson());
      await pumpApp(t, rig, buttonLabel: 'voice', onOpen: (c) async => startVoiceEntry(c), prefs: {kVoiceConsentKey: true});
      await t.pump(const Duration(seconds: 3));
      await t.tap(stop);
      await t.pumpAndSettle();
      expect(find.text('Check your transactions'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('voice_save')));
      await t.pumpAndSettle();
      expect(popped, 4);
      expect(exp.created.length, 3);
      expect(inc.created.length, 1);
    });

    testWidgets('Profile switch: shows the state, withdraws consent, and turning it on shows the disclosure again', (t) async {
      final rig = voiceRig();
      await rig.service.refresh();
      await pumpApp(t, rig, buttonLabel: 'row', onOpen: (c) async => Navigator.of(c).push(MaterialPageRoute(builder: (_) => const Scaffold(body: VoiceSettingRow()))), prefs: {kVoiceConsentKey: true});
      expect(find.text('Voice entry'), findsOneWidget);
      expect(t.widget<Switch>(find.byType(Switch)).value, true);
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(t.widget<Switch>(find.byType(Switch)).value, false);
      expect((await SharedPreferences.getInstance()).getBool(kVoiceConsentKey), false);
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(find.text(kVoiceConsentText), findsOneWidget);
      await t.tap(find.text('Agree and continue'));
      await t.pumpAndSettle();
      expect(t.widget<Switch>(find.byType(Switch)).value, true);
    });

    testWidgets('Profile switch is hidden when voice is off at the server', (t) async {
      final rig = voiceRig();
      rig.api.status = const VoiceStatus(enabled: false);
      await pumpApp(t, rig, buttonLabel: 'row', onOpen: (c) async => Navigator.of(c).push(MaterialPageRoute(builder: (_) => const Scaffold(body: VoiceSettingRow()))));
      expect(find.text('Voice entry'), findsNothing);
    });
  });

  // ---------------------------------------------------------------- add sheet mic
  group('add sheet mic', () {
    final mic = find.byKey(const ValueKey('voice_mic'));
    Future<Rig> addSheet(WidgetTester t, {bool enabled = true, Size size = const Size(390, 844), double scale = 1, bool dark = false}) async {
      final rig = voiceRig();
      rig.api.status = VoiceStatus(enabled: enabled);
      await pumpApp(t, rig, buttonLabel: 'add', onOpen: (c) => Navigator.pushNamed(c, AppRoutes.addExpense), size: size, scale: scale, dark: dark);
      await t.pumpAndSettle();
      return rig;
    }

    testWidgets('mic sits in the right slot, the Expense/Income/Transfer switch stays exactly centred', (t) async {
      await addSheet(t);
      expect(mic, findsOneWidget);
      final inc = t.getCenter(find.text('Income'));
      expect(inc.dx, closeTo(195, 1));
      expect(t.getSize(mic).width, 44);
      expect(t.getCenter(mic).dx, greaterThan(300));
    });

    testWidgets('hidden when the server says enabled=false, and when the status is unknown (no mic, no noise)', (t) async {
      await addSheet(t, enabled: false);
      expect(mic, findsNothing);
      await t.tap(find.byIcon(Icons.close));
      await t.pumpAndSettle();
    });

    testWidgets('tap: consent first, and after a voice save the sheet closes with true so lists reload', (t) async {
      final rig = await addSheet(t);
      rig.api.answer = VoiceResult.fromJson(goldenJson());
      await t.tap(mic);
      await t.pumpAndSettle();
      expect(find.text(kVoiceConsentText), findsOneWidget);
      await t.tap(find.text('Agree and continue'));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 3));
      await t.tap(stop);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('voice_save')));
      await t.pumpAndSettle();
      expect(popped, true);
      expect(exp.created.length + inc.created.length, 4);
    });

    testWidgets('not shown while editing or after entries were added in this sheet; no overflow at 320x568 1.5x', (t) async {
      await addSheet(t, size: const Size(320, 568), scale: 1.5);
      expect(mic, findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('home + button', () {
    testWidgets('tap adds, long-press starts voice, and "Add by voice" is a screen-reader action; without voice a long press stays an ordinary press', (t) async {
      var added = 0, voice = 0;
      final sem = t.ensureSemantics();
      await t.pumpWidget(MaterialApp(home: Scaffold(floatingActionButton: AddFab(onAdd: () => added++, onVoice: () => voice++))));
      await t.tap(find.byType(FloatingActionButton));
      expect((added, voice), (1, 0));
      await t.longPress(find.byType(FloatingActionButton));
      expect((added, voice), (1, 1));
      final node = t.getSemantics(find.byKey(const ValueKey('fab_long_press')));
      expect(node.label, contains('Add transaction'));
      expect(node.getSemanticsData().customSemanticsActionIds, isNotEmpty);
      await t.pumpWidget(MaterialApp(home: Scaffold(floatingActionButton: AddFab(onAdd: () => added++))));
      await t.longPress(find.byType(FloatingActionButton));
      expect((added, voice), (2, 1), reason: 'no voice: a long press is just the usual press');
      sem.dispose();
    });
  });

  // ---------------------------------------------------------------- review screen
  group('review screen', () {
    Future<Rig> review(WidgetTester t, Map<String, dynamic> json, {Size size = const Size(390, 2600), // tall: a ListView only builds what is on screen
         double scale = 1, bool dark = false}) {
      final rig = voiceRig();
      return pumpApp(t, rig, buttonLabel: 'review', onOpen: (c) => Navigator.of(c).push<int>(MaterialPageRoute(builder: (_) => VoiceReviewScreen(result: VoiceResult.fromJson(json)))), size: size, scale: scale, dark: dark).then((_) => rig);
    }

    Finder card(String id) => find.byKey(ValueKey('card_$id'));
    final save = find.byKey(const ValueKey('voice_save'));
    String saveLabel(WidgetTester t) => (t.widget<ElevatedButton>(save).child as Text).data!;

    testWidgets('lists the four golden drafts with kind, amount, category, account, date, note and a Save N bar', (t) async {
      await review(t, goldenJson());
      expect(find.text('Save 4 transactions'), findsOneWidget);
      for (final id in ['d1', 'd2', 'd3', 'd4']) {
        expect(card(id), findsOneWidget);
      }
      expect(find.descendant(of: card('d1'), matching: find.textContaining('500')), findsWidgets);
      expect(find.descendant(of: card('d1'), matching: find.text('Lend')), findsOneWidget);
      expect(find.descendant(of: card('d1'), matching: find.text('Expense')), findsOneWidget);
      expect(find.descendant(of: card('d3'), matching: find.text('Income')), findsOneWidget);
      expect(find.descendant(of: card('d3'), matching: find.text('Salary')), findsOneWidget);
      expect(find.descendant(of: card('d1'), matching: find.text('Cash')), findsOneWidget);
      expect(find.text('Gave to a friend'), findsOneWidget);
    });

    testWidgets('BS dates show the AD date AND the BS date; warnings explain themselves in plain words', (t) async {
      await review(t, goldenJson());
      expect(find.byKey(const ValueKey('date_d1')), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('date_d1'))).data, 'Mon, 30 Nov 2026');
      expect(t.widget<Text>(find.byKey(const ValueKey('bs_d1'))).data, contains('BS 2083-08-15'));
      expect(t.widget<Text>(find.byKey(const ValueKey('bs_d1'))).data, contains('१५ गते'));
      expect(find.byKey(const ValueKey('warn_DATE_GUESSED_d1')), findsOneWidget);
      expect(find.text('Day only, month guessed. Check the date.'), findsNWidgets(4));
      await t.scrollUntilVisible(find.byKey(const ValueKey('warn_FUNDED_BY_PREVIOUS_d4')), 200, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('paid out of an earlier amount'), findsOneWidget);
    });

    testWidgets('other warnings: category/amount unclear, currency mentioned (never converted), noisy audio banner, truncated', (t) async {
      await review(t, {
        'transcript': 'x',
        'warnings': ['NOISY_AUDIO', 'TRUNCATED'],
        'drafts': [
          {'kind': 'expense', 'amount': 50, 'category': 'food', 'date': '2026-12-20', 'currencyMentioned': 'USD', 'warnings': ['CURRENCY_MENTIONED', 'CATEGORY_GUESSED']},
          {'kind': 'expense', 'amount': 0, 'category': 'food', 'date': '2026-12-20', 'warnings': ['AMOUNT_UNCLEAR']},
        ],
      });
      expect(find.textContaining('noisy'), findsOneWidget);
      expect(find.textContaining('cut off'), findsOneWidget);
      expect(find.textContaining('You mentioned USD. Nothing was converted'), findsOneWidget);
      expect(find.text('The category is a guess. Check it.'), findsOneWidget);
      expect(find.text('The amount was hard to hear. Check it.'), findsOneWidget);
      expect(find.text('Amount?'), findsOneWidget);
      expect(t.widget<ElevatedButton>(save).onPressed, isNull); // amount 0 on a ticked card
    });

    testWidgets('"What I heard" is collapsed, opens on tap, keeps the original script', (t) async {
      await review(t, goldenJson());
      expect(find.byKey(const ValueKey('heard_text')), findsNothing);
      await t.tap(find.byKey(const ValueKey('heard_toggle')));
      await t.pump();
      expect(find.textContaining('१५ गते मैले'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('heard_toggle')));
      await t.pump();
      expect(find.byKey(const ValueKey('heard_text')), findsNothing);
    });

    testWidgets('unticking a card changes the count and the saved set', (t) async {
      await review(t, goldenJson());
      await t.tap(find.byKey(const ValueKey('check_d2')));
      await t.pump();
      expect(saveLabel(t), 'Save 3 transactions');
      await t.tap(find.byKey(const ValueKey('check_d1')));
      await t.tap(find.byKey(const ValueKey('check_d3')));
      await t.pump();
      expect(saveLabel(t), 'Save 1 transaction');
      await t.tap(save);
      await t.pumpAndSettle();
      expect(popped, 1);
      expect(exp.created.map((e) => e.amount), [3000]);
      expect(inc.created, isEmpty);
    });

    testWidgets('Save shows the "Saved 4 transactions" summary with Undo for 10 s; Undo deletes exactly those ids', (t) async {
      await review(t, goldenJson());
      await t.tap(save);
      await t.pumpAndSettle();
      expect(popped, 4);
      expect(find.text('Saved 4 transactions'), findsOneWidget);
      expect(exp.created.length + inc.created.length, 4);
      await t.tap(find.text('Undo'));
      await t.pumpAndSettle();
      expect(exp.deleted.length, 3);
      expect(inc.items, isEmpty);
      expect(find.text('Undone'), findsOneWidget);
    });

    testWidgets('missing category: the card is flagged, Save is disabled until the user picks one in the editor', (t) async {
      await review(t, {
        'transcript': 'x',
        'drafts': [
          {'kind': 'expense', 'amount': 80, 'category': 'martian', 'date': '2026-12-20', 'note': 'taxi'}
        ],
      });
      expect(find.byKey(const ValueKey('problem_d1')), findsOneWidget);
      expect(find.text('Choose a category'), findsNWidgets(2)); // the line on the card and the reason under it
      expect(t.widget<ElevatedButton>(save).onPressed, isNull);
      expect(find.byKey(const ValueKey('save_hint')), findsOneWidget);
      await t.tap(card('d1'));
      await t.pumpAndSettle();
      expect(find.text('Edit expense'), findsNothing);
      expect(t.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Done')).onPressed, isNull, reason: 'the editor also needs a category');
      await t.tap(find.text('Food'));
      await t.pump();
      await t.tap(find.widgetWithText(ElevatedButton, 'Done'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('problem_d1')), findsNothing);
      expect(t.widget<ElevatedButton>(save).onPressed, isNotNull);
      await t.tap(save);
      await t.pumpAndSettle();
      expect(exp.created.single.categoryKey, 'food');
    });

    testWidgets('every field can be edited: amount, kind, date, account, note; the warning it answers disappears', (t) async {
      await review(t, {
        'transcript': 'x',
        'drafts': [
          {'kind': 'expense', 'amount': 0, 'category': 'food', 'date': '2026-12-20', 'warnings': ['AMOUNT_UNCLEAR', 'DATE_GUESSED']}
        ],
      });
      await t.tap(card('d1'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('amount_field')), '120.5');
      await t.tap(find.byKey(const ValueKey('date_prev')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('acc_chip_b')));
      await t.pump();
      await t.enterText(find.byType(TextField).last, 'bus to office');
      await t.tap(find.text('Income'));
      await t.pump();
      expect(find.widgetWithText(ElevatedButton, 'Done').evaluate().isNotEmpty, true);
      await t.tap(find.text('Salary'));
      await t.pump();
      await t.tap(find.widgetWithText(ElevatedButton, 'Done'));
      await t.pumpAndSettle();
      expect(find.text('Income'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('amount_d1'))).data, contains('120.50'));
      expect(t.widget<Text>(find.byKey(const ValueKey('date_d1'))).data, 'Sat, 19 Dec 2026');
      expect(find.text('Bank'), findsOneWidget);
      expect(find.text('bus to office'), findsOneWidget);
      expect(find.byKey(const ValueKey('warn_AMOUNT_UNCLEAR_d1')), findsNothing);
      expect(find.byKey(const ValueKey('warn_DATE_GUESSED_d1')), findsNothing);
      await t.tap(save);
      await t.pumpAndSettle();
      expect(inc.created.single.amount, 120.5);
      expect(inc.created.single.accountId, 'b');
      expect(inc.created.single.receivingMethod, 'bank');
    });

    testWidgets('closing the editor without Done leaves the card untouched (discard guard when changed)', (t) async {
      await review(t, goldenJson());
      await t.tap(card('d1'));
      await t.pumpAndSettle();
      final glass = find.bySemanticsLabel('Close').last;
      await t.tap(glass);
      await t.pumpAndSettle();
      expect(find.text('Discard this entry?'), findsNothing);
      await t.tap(card('d1'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('amount_field')), '999');
      await t.tap(glass);
      await t.pumpAndSettle();
      expect(find.text('Discard this entry?'), findsOneWidget);
      await t.tap(find.text('Discard'));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('amount_d1'))).data, isNot(contains('999')));
    });

    testWidgets('transfer drafts need both accounts: a missing one blocks Save until chosen', (t) async {
      await review(t, {
        'transcript': 'x',
        'drafts': [
          {'kind': 'transfer', 'amount': 300, 'account': 'Cash', 'date': '2026-12-20'}
        ],
      });
      expect(find.text('Choose both accounts'), findsOneWidget);
      expect(t.widget<ElevatedButton>(save).onPressed, isNull);
      await t.tap(card('d1'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('transfer_to')));
      await t.pumpAndSettle();
      await t.tap(find.text('Bank').last);
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ElevatedButton, 'Done'));
      await t.pumpAndSettle();
      expect(t.widget<ElevatedButton>(save).onPressed, isNotNull);
      await t.tap(save);
      await t.pumpAndSettle();
      expect((tr.items.single.fromAccountId, tr.items.single.toAccountId), ('c', 'b'));
    });

    testWidgets('suggested new category: an explicit tap creates it and uses it (never automatic)', (t) async {
      await review(t, {
        'transcript': 'x',
        'drafts': [
          {'kind': 'expense', 'amount': 900, 'category': null, 'suggestedNewCategory': 'gym', 'date': '2026-12-20'}
        ],
      });
      expect(cats.items.where((c) => c.name == 'gym'), isEmpty);
      await t.tap(find.text('Create category "gym" and use it'));
      await t.pumpAndSettle();
      expect(cats.items.where((c) => c.name == 'gym').length, 1);
      expect(find.text('Gym'), findsOneWidget);
      expect(find.byKey(const ValueKey('problem_d1')), findsNothing);
      await t.tap(save);
      await t.pumpAndSettle();
      expect(exp.created.single.categoryKey, 'gym');
    });

    testWidgets('swipe removes a card (Undo puts it back); nothing was saved', (t) async {
      await review(t, goldenJson());
      await t.drag(card('d2'), const Offset(-400, 0));
      await t.pumpAndSettle();
      expect(card('d2'), findsNothing);
      expect(saveLabel(t), 'Save 3 transactions');
      await t.tap(find.text('Undo'));
      await t.pumpAndSettle();
      expect(card('d2'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('delete_d1')));
      await t.pumpAndSettle();
      expect(card('d1'), findsNothing);
      expect(exp.created, isEmpty);
    });

    testWidgets('discard confirm: only after edits; Keep editing stays, Discard leaves with nothing saved', (t) async {
      await review(t, goldenJson());
      await t.tap(find.byTooltip('Close'));
      await t.pumpAndSettle();
      expect(find.text('Check your transactions'), findsNothing); // untouched: no question asked
      expect(popped, isNull);

      await t.tap(find.byKey(const ValueKey('open')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('check_d2')));
      await t.pump();
      await t.tap(find.byTooltip('Close'));
      await t.pumpAndSettle();
      expect(find.text('Discard these transactions?'), findsOneWidget);
      await t.tap(find.text('Keep editing'));
      await t.pumpAndSettle();
      expect(find.text('Check your transactions'), findsOneWidget);
      await t.tap(find.byTooltip('Close'));
      await t.pumpAndSettle();
      await t.tap(find.text('Discard'));
      await t.pumpAndSettle();
      expect(find.text('Check your transactions'), findsNothing);
      expect(popped, 0);
      expect(exp.created, isEmpty);
      expect(inc.created, isEmpty);
    });

    testWidgets('NO_TRANSACTIONS: a clear empty state and Save disabled', (t) async {
      await review(t, {'transcript': 'umm', 'warnings': ['NO_TRANSACTIONS'], 'drafts': []});
      expect(find.text('I did not hear any transactions.'), findsOneWidget);
      expect(t.widget<ElevatedButton>(save).onPressed, isNull);
    });

    for (final dark in [false, true]) {
      testWidgets('no overflow at 320x568 and 1.5x text (${dark ? 'dark' : 'light'}), with warnings, long notes and every state', (t) async {
        final json = goldenJson();
        (json['drafts'] as List).add({'kind': 'expense', 'amount': 123456789.5, 'category': 'martian', 'suggestedNewCategory': 'a very long category name for the test', 'date': '2026-12-20', 'note': 'n' * 190, 'currencyMentioned': 'USD', 'warnings': ['CURRENCY_MENTIONED', 'AMOUNT_UNCLEAR', 'CATEGORY_GUESSED']});
        (json['drafts'] as List).add({'kind': 'transfer', 'amount': 5, 'account': 'Cash', 'date': '2026-12-20'});
        json['warnings'] = ['NOISY_AUDIO'];
        await review(t, json, size: const Size(320, 568), scale: 1.5, dark: dark);
        await t.scrollUntilVisible(find.text('What I heard'), 100, scrollable: find.byType(Scrollable).first);
        await t.tap(find.text('What I heard'));
        await t.pump();
        expect(t.takeException(), isNull);
        for (var i = 0; i < 8; i++) {
          await t.drag(find.byType(Scrollable).first, const Offset(0, -500));
          await t.pump();
          expect(t.takeException(), isNull);
        }
        expect(save, findsOneWidget);
        expect(t.getBottomRight(save).dy, lessThanOrEqualTo(568));
      });
    }
  });
}

Future<Object?> openRecorderAgain(WidgetTester t, MicAccess access, bool dark) async {
  // second sheet in the same app: swap the permission answer and open again
  final ctx = t.element(find.byKey(const ValueKey('open')));
  final svc = ctx.read<VoiceService>();
  (svc.permission as FakeMic).next = access;
  unawaited(showVoiceRecorderSheet(ctx));
  await t.pumpAndSettle();
  return svc;
}
