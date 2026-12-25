import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flowance/core/json_safe.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/secure_http.dart';
import 'package:flowance/core/voice/voice_context.dart';
import 'package:flowance/core/voice/voice_drafts.dart';
import 'package:flowance/core/voice/voice_files.dart';
import 'package:flowance/core/voice/voice_models.dart';
import 'package:flowance/core/voice/voice_service.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/models/catalog_models.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/models/income_model.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_repos.dart';
import 'support/voice_fakes.dart';

Category cat(String name, String type, int i) => Category(id: '$type$name', name: name, type: type, sortOrder: i, createdAt: DateTime(2025));
final cats = [
  for (final e in ['food', 'lend', 'snacks', 'rent'].indexed) cat(e.$2, 'expense', e.$1),
  cat('salary', 'income', 0),
];
final accounts = [const Account(id: 'c', name: 'Cash', type: AccountType.cash), const Account(id: 'b', name: 'Bank'), const Account(id: 'x', name: 'Old', archived: true)];
final today = DateTime(2026, 12, 25);

List<ReviewItem> golden() => buildReviewItems(
      VoiceResult.fromJson(goldenJson()),
      accounts: accounts,
      expenseCategories: ['food', 'lend', 'snacks', 'rent'],
      incomeCategories: ['salary'],
      lastUsedAccountId: null,
      today: today,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('context builder', () {
    test('today, offset, currency, language, the user\'s own category order and active account names only', () {
      final now = DateTime(2026, 12, 25, 9, 30);
      final c = buildVoiceContext(now: now, currency: 'NPR', uiLanguage: 'en', categories: cats, accounts: accounts);
      expect(c['today'], '2026-12-25');
      expect(c['tzOffsetMinutes'], now.timeZoneOffset.inMinutes);
      expect(c['currency'], 'NPR');
      expect(c['uiLanguage'], 'en');
      // The user's own rows come first, in their order (built-in names without a row are appended, exactly like the add form).
      expect(((c['categories'] as Map)['expense'] as List).take(4), ['food', 'lend', 'snacks', 'rent']);
      expect(((c['categories'] as Map)['income'] as List).first, 'salary');
      expect(c['accounts'], ['Cash', 'Bank']); // archived one is not offered
      expect(c.keys.toSet(), {'today', 'tzOffsetMinutes', 'currency', 'uiLanguage', 'categories', 'accounts'}); // no ids, balances or amounts
    });

    test('empty catalog falls back to the built-in names; duplicates and blanks are dropped; lists are capped', () {
      final c = buildVoiceContext(now: today, currency: 'USD', uiLanguage: 'ne', categories: const [], accounts: [const Account(id: '1', name: ' Cash '), const Account(id: '2', name: 'cash'), const Account(id: '3', name: '')]);
      expect((c['categories'] as Map)['expense'], contains('food'));
      expect((c['categories'] as Map)['income'], contains('salary'));
      expect(c['accounts'], ['Cash']);
      final many = buildVoiceContext(now: today, currency: 'USD', uiLanguage: 'en', categories: [for (var i = 0; i < 300; i++) cat('c$i', 'expense', i)], accounts: const []);
      expect(((many['categories'] as Map)['expense'] as List).length, 100);
    });
  });

  group('parsing the server answer (untrusted)', () {
    test('golden answer parses', () {
      final r = VoiceResult.fromJson(goldenJson());
      expect(r.drafts.map((d) => d.amount), [500, 50, 10000, 3000]);
      expect(r.drafts[3].warnings, containsAll(['DATE_GUESSED', 'FUNDED_BY_PREVIOUS']));
      expect(r.transcript, contains('गते'));
    });

    test('garbage is survived: unknown kind dropped, bad amount becomes AMOUNT_UNCLEAR, text capped, at most 20 drafts', () {
      final r = VoiceResult.fromJson({
        'transcript': 5,
        'drafts': [
          'nope',
          {'kind': 'wizard', 'amount': 5},
          {'kind': 'expense', 'amount': -3, 'note': 'x' * 900},
          {'kind': 'expense', 'amount': 1e12},
          {'kind': 'income', 'amount': '12.5', 'date': 'not a date'},
          for (var i = 0; i < 40; i++) {'kind': 'expense', 'amount': 1},
        ],
      });
      expect(r.drafts.length, 20);
      expect(r.drafts[0].amount, 0);
      expect(r.drafts[0].warnings, contains('AMOUNT_UNCLEAR'));
      expect(r.drafts[0].note!.length, 200);
      expect(r.drafts[1].warnings, contains('AMOUNT_UNCLEAR'));
      expect(r.drafts[2].amount, 12.5);
      expect(r.drafts[2].date, isNull);
    });
  });

  group('draft -> review item -> transaction', () {
    test('golden example: four drafts map onto the user\'s categories with the returned dates, Cash as the default account', () {
      final items = golden();
      expect(items.map((i) => (i.kind, i.amount, i.category, i.date)), [
        (VoiceKind.expense, 500.0, 'lend', DateTime(2026, 11, 30)),
        (VoiceKind.expense, 50.0, 'snacks', DateTime(2026, 11, 30)),
        (VoiceKind.income, 10000.0, 'salary', DateTime(2026, 12, 1)),
        (VoiceKind.expense, 3000.0, 'rent', DateTime(2026, 12, 2)),
      ]);
      expect(items.every((i) => i.accountId == 'c' && i.valid && i.checked), true);
      expect(items[0].showsBs, true);
    });

    test('unknown category stays null (user must pick); archived/unknown account falls back; transfers need two different accounts', () {
      final r = VoiceResult.fromJson({
        'drafts': [
          {'kind': 'expense', 'amount': 5, 'category': 'martian'},
          {'kind': 'transfer', 'amount': 100, 'account': 'Cash', 'toAccount': 'Cash'},
          {'kind': 'transfer', 'amount': 100, 'account': 'Cash', 'toAccount': 'bank'},
          {'kind': 'expense', 'amount': 5, 'category': 'FOOD', 'account': 'Old'},
        ],
      });
      final items = buildReviewItems(r, accounts: accounts, expenseCategories: ['food'], incomeCategories: [], lastUsedAccountId: 'b', today: today);
      expect(items[0].category, isNull);
      expect(items[0].valid, false);
      expect(items[0].problem, 'Choose a category');
      expect(items[1].valid, false); // from == to
      expect(items[2].valid, true);
      expect(items[2].toAccountId, 'b');
      expect(items[3].category, 'food'); // case-insensitive match onto the user's spelling
      expect(items[3].accountId, 'b'); // 'Old' is archived: last used account
      expect(items[0].date, today); // no date given: today, flagged
      expect(items[0].warnings, contains('DATE_GUESSED'));
    });

    test('future dates are clamped to today', () {
      final r = VoiceResult.fromJson({'drafts': [{'kind': 'expense', 'amount': 5, 'category': 'food', 'date': '2027-03-01'}]});
      final i = buildReviewItems(r, accounts: accounts, expenseCategories: ['food'], incomeCategories: [], lastUsedAccountId: null, today: today).single;
      expect(i.date, today);
    });

    test('save writes only checked, valid items through the repositories; legacy method string = account name; undo deletes exactly those ids', () async {
      final items = golden();
      items[1].checked = false; // user unticked the snacks
      items[3].note = ''; // description falls back to the category
      final exp = FakeExpenses(), inc = FakeIncomes(), tr = FakeTransfers();
      var n = 0;
      final out = await saveReviewItems(items, accounts: accounts, expenses: _Numbered(exp, () => 'e${++n}'), incomes: inc, transfers: tr);
      expect(out.saved.length, 3);
      expect(out.failed, isEmpty);
      expect(exp.created.map((e) => (e.amount, e.categoryKey, e.date, e.paymentMethod, e.accountId)), [
        (500.0, 'lend', DateTime(2026, 11, 30), 'cash', 'c'),
        (3000.0, 'rent', DateTime(2026, 12, 2), 'cash', 'c'),
      ]);
      expect(exp.created[0].description, 'Gave to a friend');
      expect(exp.created[1].description, 'Rent');
      expect(inc.created.single.amount, 10000);
      expect(inc.created.single.category, 'salary');
      expect(inc.created.single.receivingMethod, 'cash');
      // nothing of the recording travels with the saved rows
      expect(exp.created.map((e) => '${e.note}${e.description}${e.tags}').join(), isNot(contains('गते')));

      final removed = await undoSaved(out.saved, expenses: exp, incomes: inc, transfers: tr);
      expect(removed, 3);
      expect(exp.deleted.toSet(), {'e1', 'e2'});
      expect(inc.items, isEmpty);
    });

    test('an invalid or unchecked card is never saved; a repository failure is reported and the others still save', () async {
      final items = golden();
      items[0].category = null; // invalid
      final exp = FakeExpenses(), inc = _FailingIncomes();
      final out = await saveReviewItems(items, accounts: accounts, expenses: exp, incomes: inc, transfers: FakeTransfers());
      expect(exp.created.map((e) => e.categoryKey), ['snacks', 'rent']);
      expect(out.failed.map((i) => i.id), ['d3']);
      expect(out.saved.length, 2);
    });

    test('transfer is saved with both accounts', () async {
      final r = VoiceResult.fromJson({'drafts': [{'kind': 'transfer', 'amount': 700, 'account': 'Cash', 'toAccount': 'Bank', 'date': '2026-12-20'}]});
      final items = buildReviewItems(r, accounts: accounts, expenseCategories: [], incomeCategories: [], lastUsedAccountId: null, today: today);
      final tr = FakeTransfers();
      final out = await saveReviewItems(items, accounts: accounts, expenses: FakeExpenses(), incomes: FakeIncomes(), transfers: tr);
      expect(out.saved.single.kind, VoiceKind.transfer);
      expect((tr.items.single.fromAccountId, tr.items.single.toAccountId, tr.items.single.amount), ('c', 'b', 700.0));
    });
  });

  group('error mapping', () {
    VoiceFailure k(Object e) => mapVoiceError(e).kind;
    test('statuses and codes', () {
      expect(k(ApiException(429, 'x', retryAfter: const Duration(seconds: 7))), VoiceFailure.rateLimited);
      expect(mapVoiceError(ApiException(429, 'x', retryAfter: const Duration(seconds: 7))).retryAfter, const Duration(seconds: 7));
      expect(k(ApiException(413, 'x', code: 'VOICE_TOO_LARGE')), VoiceFailure.tooLarge);
      expect(k(ApiException(400, 'x', code: 'VOICE_BAD_AUDIO')), VoiceFailure.badAudio);
      expect(k(ApiException(503, 'x', code: 'VOICE_DISABLED')), VoiceFailure.disabled);
      expect(k(ApiException(422, 'x', code: 'VOICE_BAD_OUTPUT')), VoiceFailure.badOutput);
      expect(k(ApiException(422, 'x', code: 'VOICE_SILENT')), VoiceFailure.silent);
      expect(k(ApiException(503, 'x', code: 'VOICE_BUSY', retryAfter: const Duration(seconds: 30))), VoiceFailure.busy);
      expect(mapVoiceError(ApiException(503, 'x', code: 'VOICE_BUSY', retryAfter: const Duration(seconds: 30))).retryAfter, const Duration(seconds: 30));
      expect(const VoiceError(VoiceFailure.busy).retryable, isTrue);
      expect(const VoiceError(VoiceFailure.badOutput).retryable, isFalse); // the user records again, nothing is kept
      expect(const VoiceError(VoiceFailure.silent).retryable, isFalse);
      expect(k(ApiException(503, 'x', code: 'VOICE_PROVIDER_ERROR')), VoiceFailure.providerError);
      expect(k(ApiException(504, 'x', code: 'VOICE_TIMEOUT')), VoiceFailure.timeout);
      expect(k(TimeoutException('t')), VoiceFailure.timeout);
      expect(k(const SocketException('down')), VoiceFailure.offline);
      expect(k(http.ClientException('x')), VoiceFailure.offline);
      expect(k(ApiException(500, 'boom')), VoiceFailure.other);
    });
    test('messages are ours, never the server text; offline says the exact words', () {
      expect(mapVoiceError(ApiException(500, 'SELECT * FROM secrets')).message, isNot(contains('SELECT')));
      expect(const VoiceError(VoiceFailure.offline).message, 'Voice notes need an internet connection. Your recording is not saved.');
      expect(const VoiceError(VoiceFailure.disabled).retryable, false);
      expect(const VoiceError(VoiceFailure.providerError).retryable, true);
    });
  });

  group('VoiceService: status gating and consent', () {
    test('enabled=true shows the mic; the answer is cached; enabled=false hides it; failure hides quietly and retries after a minute', () async {
      var now = DateTime(2026, 1, 1, 12);
      final rig = voiceRig(clock: () => now);
      await rig.service.refresh();
      expect(rig.service.available, true);
      await rig.service.refresh();
      expect(rig.api.statusCalls, 1);
      now = now.add(const Duration(minutes: 11));
      rig.api.status = const VoiceStatus(enabled: false);
      await rig.service.refresh();
      expect(rig.api.statusCalls, 2);
      expect(rig.service.available, false);

      final bad = voiceRig(clock: () => now);
      bad.api.statusError = ApiException(500, 'x');
      await bad.service.refresh();
      expect(bad.service.available, false);
      await bad.service.refresh();
      expect(bad.api.statusCalls, 1);
      now = now.add(const Duration(seconds: 61));
      bad.api.statusError = null;
      await bad.service.refresh();
      expect(bad.service.available, true);
    });

    test('concurrent refreshes share one request; 503 VOICE_DISABLED during a parse hides the feature', () async {
      final rig = voiceRig();
      await Future.wait([rig.service.refresh(), rig.service.refresh(), rig.service.refresh()]);
      expect(rig.api.statusCalls, 1);
      rig.api.parseError = ApiException(503, 'off', code: 'VOICE_DISABLED');
      await expectLater(rig.service.parse([1], {}), throwsA(isA<VoiceError>().having((e) => e.kind, 'kind', VoiceFailure.disabled)));
      expect(rig.service.available, false);
    });

    test('status JSON parsing and clamping', () {
      final s = VoiceStatus.fromJson({'enabled': true, 'maxSeconds': 99999, 'maxBytes': 6291456});
      expect(s.maxSeconds, 600);
      expect(VoiceStatus.fromJson(<String, dynamic>{'enabled': 'yes'}).enabled, false);
    });

    test('consent: never asked = no; agree stores it; withdraw stores false; logout wipe key removes it', () async {
      final rig = voiceRig();
      expect(await rig.service.loadConsent(), false);
      await rig.service.setConsent(true);
      expect(await voiceRig().service.loadConsent(), true);
      await rig.service.setConsent(false);
      expect(await voiceRig().service.loadConsent(), false);
      await rig.service.setConsent(true);
      (await SharedPreferences.getInstance()).remove(kVoiceConsentKey);
      expect(await voiceRig().service.loadConsent(), false);
    });
  });

  group('transport: multipart upload', () {
    const base = 'https://api.test';
    Future<(ApiClient, AuthService)> client(MockClient c) async {
      FlutterSecureStorage.setMockInitialValues({'token': 't1', 'refreshToken': 'r1', 'user': jsonEncode({'id': 'u1', 'email': 'a@b.c', 'firstName': 'A', 'lastName': 'B', 'isEmailVerified': true})});
      final a = AuthService(http: SecureHttp(client: c, baseUrl: base), onSignedOut: () async {});
      await a.ready;
      return (ApiClient(a, http: SecureHttp(client: c, baseUrl: base), sleep: (_) async {}), a);
    }

    test('parts audio (voice.m4a, audio/mp4) and context; bearer to the configured host only; Idempotency-Key; no redirect', () async {
      late http.BaseRequest seen;
      late List<int> body;
      final c = MockClient((r) async {
        seen = r;
        body = r.bodyBytes;
        return http.Response.bytes(utf8.encode(jsonEncode(goldenJson())), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
      final (api, _) = await client(c);
      final ctx = {'today': '2026-12-25'};
      final audio = List<int>.generate(300, (i) => i % 256);
      final res = await api.postMultipart('/voice/parse', fields: {'context': jsonEncode(ctx)}, fileField: 'audio', fileName: 'voice.m4a', contentType: 'audio/mp4', bytes: audio);
      expect(jObj(res)!['languages'], ['ne', 'en']);
      expect(seen.url.toString(), '$base/voice/parse');
      expect(seen.method, 'POST');
      expect(seen.followRedirects, false);
      expect(seen.headers['Authorization'], 'Bearer t1');
      expect(seen.headers['Idempotency-Key'], matches(RegExp(r'^[0-9a-f-]{36}$')));
      final ct = seen.headers['Content-Type']!;
      expect(ct, startsWith('multipart/form-data; boundary='));
      final boundary = ct.split('boundary=').last;
      final text = latin1.decode(body);
      expect(text, contains('--$boundary\r\nContent-Disposition: form-data; name="context"\r\n\r\n{"today":"2026-12-25"}\r\n'));
      expect(text, contains('name="audio"; filename="voice.m4a"\r\nContent-Type: audio/mp4\r\n\r\n'));
      expect(text, endsWith('\r\n--$boundary--\r\n'));
      final start = text.indexOf('audio/mp4\r\n\r\n') + 'audio/mp4\r\n\r\n'.length;
      expect(body.sublist(start, start + 300), audio);
    });

    test('401 refreshes once and replays with the same key; 5xx is NOT auto-retried; error carries the server code', () async {
      var posts = 0, refreshes = 0;
      final keys = <String?>[];
      final c = MockClient((r) async {
        if (r.url.path == '/auth/refresh') {
          refreshes++;
          return http.Response(jsonEncode({'token': 't2', 'refreshToken': 'r2'}), 200);
        }
        posts++;
        keys.add(r.headers['Idempotency-Key']);
        if (r.headers['Authorization'] == 'Bearer t1') return http.Response('{}', 401);
        return http.Response(jsonEncode({'statusCode': 503, 'code': 'VOICE_PROVIDER_ERROR', 'message': 'try later'}), 503);
      });
      final (api, _) = await client(c);
      Future<dynamic> up() => api.postMultipart('/voice/parse', fields: const {}, fileField: 'audio', fileName: 'voice.m4a', contentType: 'audio/mp4', bytes: [1, 2, 3]);
      await expectLater(up(), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'VOICE_PROVIDER_ERROR').having((e) => e.status, 'status', 503)));
      expect(refreshes, 1);
      expect(posts, 2); // original + replay, no 5xx retry
      expect(keys[0], keys[1]);
    });

    test('a network failure is not retried (the user decides) and the abort trigger is wired', () async {
      var n = 0;
      final c = MockClient((_) async {
        n++;
        throw const SocketException('down');
      });
      final (api, _) = await client(c);
      await expectLater(api.postMultipart('/voice/parse', fields: const {}, fileField: 'audio', fileName: 'voice.m4a', contentType: 'audio/mp4', bytes: [1], abort: Completer<void>().future), throwsA(isA<SocketException>()));
      expect(n, 1);
    });
  });

  group('voice files', () {
    test('new files live in the private voice dir; delete, sweep and wipe remove them', () async {
      final tmp = await Directory.systemTemp.createTemp('voicetest');
      voiceDirOverride = () async => Directory('${tmp.path}/voice');
      addTearDown(() async {
        voiceDirOverride = null;
        await tmp.delete(recursive: true);
      });
      final a = await newVoiceFilePath(), b = await newVoiceFilePath();
      expect(a, endsWith('.wav'));
      expect(a, isNot(b));
      await File(a).writeAsBytes([1, 2]);
      await File(b).writeAsBytes([3]);
      await deleteVoiceFile(a);
      expect(File(a).existsSync(), false);
      await deleteVoiceFiles(); // app start sweep / logout wipe
      expect(File(b).existsSync(), false);
      expect(Directory('${tmp.path}/voice').existsSync(), false);
      await deleteVoiceFiles(); // nothing there: no throw
      const store = DiskVoiceStore();
      final p = await store.newPath();
      await File(p).writeAsBytes([9, 9, 9]);
      expect(await store.takeBytes(p), [9, 9, 9]);
      expect(File(p).existsSync(), false, reason: 'reading the recording deletes it in the same step');
    });
  });
}

/// Hands out ids like the real repository does.
class _Numbered extends FakeExpenses {
  final FakeExpenses inner;
  final String Function() next;
  _Numbered(this.inner, this.next);
  @override
  Future<Expense?> createExpense(Expense e, {String source = 'manual', String? batchId}) async {
    final withId = Expense(id: next(), amount: e.amount, description: e.description, category: e.category, customCategory: e.customCategory, date: e.date, paymentMethod: e.paymentMethod, note: e.note, accountId: e.accountId, createdAt: e.createdAt, updatedAt: e.updatedAt);
    return inner.createExpense(withId);
  }

  @override
  Future<bool> deleteExpense(String id, {String source = 'manual', String? batchId}) => inner.deleteExpense(id);
}

class _FailingIncomes extends FakeIncomes {
  @override
  Future<Income> createIncome(Income i, {String source = 'manual', String? batchId}) async => throw Exception('disk full');
}
