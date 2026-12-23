import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flowance/core/json_safe.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/export_service.dart';
import 'package:flowance/core/services/secure_http.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/models/income_model.dart';

const base = 'https://api.test';
final userJson = jsonEncode({'id': 'u1', 'email': 'a@b.c', 'firstName': 'A', 'lastName': 'B', 'isEmailVerified': true});

http.Response ok([Object? body]) => http.Response(jsonEncode(body ?? {}), 200, headers: {'content-type': 'application/json'});

/// Auth service with a fake network, already signed in with [token] / refresh token "r1".
Future<AuthService> signedIn(MockClient client, {String token = 't1', void Function()? onWipe}) async {
  FlutterSecureStorage.setMockInitialValues({'token': token, 'refreshToken': 'r1', 'user': userJson});
  final a = AuthService(http: SecureHttp(client: client, baseUrl: base), onSignedOut: () async => onWipe?.call());
  await a.ready;
  return a;
}

ApiClient apiFor(AuthService a, MockClient c, {List<Duration>? sleeps}) =>
    ApiClient(a, http: SecureHttp(client: c, baseUrl: base), sleep: (d) async => sleeps?.add(d));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('SecureHttp', () {
    test('refuses an http base URL in release, allows https, allows http in debug', () {
      expect(() => SecureHttp(baseUrl: 'http://api.test', releaseMode: true), throwsStateError);
      expect(() => SecureHttp(baseUrl: base, releaseMode: true), returnsNormally);
      expect(() => SecureHttp(baseUrl: 'http://10.0.0.2:3000', releaseMode: false), returnsNormally);
    });

    test('never sends the bearer token to another host (redirect refused, path cannot change host)', () async {
      final hosts = <String>[];
      final client = MockClient((r) async {
        hosts.add(r.url.host);
        expect(r.followRedirects, false);
        return http.Response('', 302, headers: {'location': 'https://evil.test/steal'});
      });
      final h = SecureHttp(client: client, baseUrl: base);
      await expectLater(h.send('GET', '/x', token: 'secret'), throwsA(isA<ApiException>()));
      expect(hosts, ['api.test']); // the redirect target was never contacted
      expect(() => h.send('GET', '@evil.test/x', token: 'secret'), throwsArgumentError);
      await expectLater(h.send('GET', '//evil.test/x', token: 'secret').catchError((_) => http.Response('', 200)), completes);
      expect(hosts.every((x) => x == 'api.test'), true);
    });

    test('times out', () async {
      final h = SecureHttp(client: MockClient((_) => Completer<http.Response>().future), baseUrl: base, timeout: const Duration(milliseconds: 50));
      await expectLater(h.send('GET', '/slow'), throwsA(isA<TimeoutException>()));
    });
  });

  group('ApiClient retry + idempotency', () {
    test('POST carries a UUID v4 Idempotency-Key and a retry after 503 reuses the same key', () async {
      final keys = <String?>[];
      var n = 0;
      final c = MockClient((r) async {
        keys.add(r.headers['Idempotency-Key']);
        return ++n == 1 ? http.Response('{}', 503) : ok({'id': 1});
      });
      final sleeps = <Duration>[];
      final api = apiFor(await signedIn(c), c, sleeps: sleeps);
      await api.post('/expenses', {'a': 1});
      expect(keys.length, 2);
      expect(keys[0], isNotNull);
      expect(keys[0], keys[1]);
      expect(keys[0], matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect(sleeps.single.inMilliseconds, inInclusiveRange(300, 550)); // backoff + jitter
    });

    test('a new logical call gets a new key; GET has none', () async {
      final keys = <String?>[];
      final c = MockClient((r) async {
        keys.add(r.headers['Idempotency-Key']);
        return ok();
      });
      final api = apiFor(await signedIn(c), c);
      await api.post('/a', {});
      await api.put('/a/1', {});
      await api.get('/a');
      expect(keys[0], isNot(keys[1]));
      expect(keys[2], isNull);
    });

    test('retries once on network error, then gives up', () async {
      var n = 0;
      final c = MockClient((_) async {
        n++;
        throw const SocketException('down');
      });
      final api = apiFor(await signedIn(c), c);
      await expectLater(api.post('/a', {}), throwsA(isA<SocketException>()));
      expect(n, 2);
    });

    test('429 honours Retry-After (and does not hang when it is huge)', () async {
      var n = 0;
      final c = MockClient((_) async => ++n == 1 ? http.Response('{}', 429, headers: {'retry-after': '2'}) : ok());
      final sleeps = <Duration>[];
      await apiFor(await signedIn(c), c, sleeps: sleeps).get('/a');
      expect(sleeps, [const Duration(seconds: 2)]);

      n = 0;
      final c2 = MockClient((_) async {
        n++;
        return http.Response('{"message":"slow down"}', 429, headers: {'retry-after': '3600'});
      });
      await expectLater(apiFor(await signedIn(c2), c2).get('/a'), throwsA(isA<ApiException>()));
      expect(n, 1);
    });

    test('4xx is not retried; error message comes from the server body', () async {
      var n = 0;
      final c = MockClient((_) async {
        n++;
        return http.Response('{"message":["bad","worse"]}', 400);
      });
      await expectLater(apiFor(await signedIn(c), c).post('/a', {}), throwsA(isA<ApiException>().having((e) => e.message, 'message', 'bad, worse')));
      expect(n, 1);
    });

    test('non-JSON success body becomes ApiException, not a crash', () async {
      final c = MockClient((_) async => http.Response('<html>', 200));
      await expectLater(apiFor(await signedIn(c), c).get('/a'), throwsA(isA<ApiException>()));
    });

    test('login is never retried', () async {
      var n = 0;
      final c = MockClient((_) async {
        n++;
        return http.Response('{}', 503);
      });
      FlutterSecureStorage.setMockInitialValues({});
      final a = AuthService(http: SecureHttp(client: c, baseUrl: base), onSignedOut: () async {});
      final r = await a.login(email: 'a@b.c', password: 'x');
      expect(r?['success'], false);
      expect(n, 1);
    });
  });

  group('401 handling', () {
    test('concurrent 401s share ONE refresh and each request is replayed with the new token', () async {
      var refreshes = 0;
      final seen = <String?>[];
      final c = MockClient((r) async {
        if (r.url.path == '/auth/refresh') {
          refreshes++;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return ok({'token': 't2', 'refreshToken': 'r2'});
        }
        final auth = r.headers['Authorization'];
        seen.add(auth);
        return auth == 'Bearer t2' ? ok({'ok': true}) : http.Response('{}', 401);
      });
      final a = await signedIn(c);
      final api = apiFor(a, c);
      final results = await Future.wait([api.get('/a'), api.get('/b'), api.get('/c')]);
      expect(results.length, 3);
      expect(refreshes, 1);
      expect(a.token, 't2');
      expect(seen.where((s) => s == 'Bearer t2').length, 3);
    });

    test('refresh rejected -> session wiped, sessionEnded set, no loop', () async {
      var calls = 0, wiped = 0;
      final c = MockClient((r) async {
        calls++;
        return http.Response('{}', 401);
      });
      final a = await signedIn(c, onWipe: () => wiped++);
      await expectLater(apiFor(a, c).get('/a'), throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)));
      expect(calls, 2); // original + one refresh. Nothing else.
      expect(a.isAuthenticated, false);
      expect(a.sessionEnded, true);
      expect(wiped, 1);
      expect(await const FlutterSecureStorage().readAll(), isEmpty);
    });

    test('a second 401 after a good refresh ends with an error, not another refresh', () async {
      var refreshes = 0;
      final c = MockClient((r) async {
        if (r.url.path == '/auth/refresh') {
          refreshes++;
          return ok({'token': 't2', 'refreshToken': 'r2'});
        }
        return http.Response('{}', 401);
      });
      await expectLater(apiFor(await signedIn(c), c).get('/a'), throwsA(isA<ApiException>()));
      expect(refreshes, 1);
    });

    test('offline during refresh keeps the session', () async {
      final c = MockClient((r) async {
        if (r.url.path == '/auth/refresh') throw const SocketException('down');
        return http.Response('{}', 401);
      });
      final a = await signedIn(c);
      await expectLater(apiFor(a, c).get('/a'), throwsA(isA<ApiException>()));
      expect(a.isAuthenticated, true);
      expect(a.sessionEnded, false);
    });
  });

  group('storage', () {
    test('logout wipes secure storage and device caches but keeps the app-lock flag', () async {
      SharedPreferences.setMockInitialValues({'appLock': true, 'preferences': '{}', 'accounts_last_used': 'x', 'user': 'legacy'});
      FlutterSecureStorage.setMockInitialValues({'token': 't', 'refreshToken': 'r', 'user': userJson, 'accounts_cache': '[]'});
      final a = AuthService(http: SecureHttp(client: MockClient((_) async => ok()), baseUrl: base)); // default wipe
      await a.ready;
      expect(a.isAuthenticated, true);
      await a.logout();
      expect(await const FlutterSecureStorage().readAll(), isEmpty);
      final p = await SharedPreferences.getInstance();
      expect(p.getKeys(), {'appLock'});
      expect(a.isAuthenticated, false);
    });

    test('tokens and profile are migrated out of SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({'token': 'old', 'refreshToken': 'oldr', 'user': userJson});
      FlutterSecureStorage.setMockInitialValues({});
      final a = AuthService(http: SecureHttp(client: MockClient((_) async => ok()), baseUrl: base));
      await a.ready;
      expect(a.token, 'old');
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
      expect(await const FlutterSecureStorage().read(key: 'user'), userJson);
    });

    test('login stores nothing secret in SharedPreferences', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final c = MockClient((_) async => http.Response(jsonEncode({'token': 'T', 'refreshToken': 'R', 'user': jsonDecode(userJson)}), 201));
      final a = AuthService(http: SecureHttp(client: c, baseUrl: base), onSignedOut: () async {});
      expect((await a.login(email: 'a@b.c', password: 'pw'))?['success'], true);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
      expect(await const FlutterSecureStorage().read(key: 'token'), 'T');
    });

    test('malformed login response is rejected without crashing', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final c = MockClient((_) async => http.Response('{"token": 5, "user": []}', 201));
      final a = AuthService(http: SecureHttp(client: c, baseUrl: base), onSignedOut: () async {});
      expect((await a.login(email: 'a@b.c', password: 'pw'))?['success'], false);
      expect(a.isAuthenticated, false);
    });
  });

  group('input trust', () {
    test('odd server JSON never throws', () {
      expect(Expense.fromJson({'id': 5, 'amount': 'abc', 'date': null, 'category': 7, 'description': [], 'tags': {}}).amount, 0);
      expect(jList('nope'), isEmpty);
      expect(jList([1, 'x', {'a': 1}]), [{'a': 1}]);
      expect(jNum(double.nan), 0);
      expect(jInt('12'), 12);
    });

    test('CSV export neutralises formulas (including tab/CR prefixes) and quotes', () {
      final csv = buildCsv([
        Expense(id: '1', amount: 1, description: '=HYPERLINK("http://x")', category: ExpenseCategory.food, date: DateTime(2026, 1, 1), note: '@cmd', createdAt: DateTime(2026), updatedAt: DateTime(2026)),
      ], [
        Income(id: 'i', amount: -5, description: '\tx', category: '+1+cmd', date: DateTime(2026, 1, 2), receivingMethod: 'cash', note: 'a,b', createdAt: DateTime(2026), updatedAt: DateTime(2026))
      ]);
      expect(csv, contains('"\'=HYPERLINK(""http://x"")"'));
      expect(csv, contains("'@cmd"));
      expect(csv, contains("'+1+cmd"));
      expect(csv, contains("'\tx"));
      expect(csv, contains('-5')); // real negative numbers stay numbers
      expect(csv, contains('"a,b"'));
    });
  });
}
