import 'dart:convert';
import 'package:flowance/core/services/exchange_rate_service.dart';
import 'package:flowance/core/services/secure_http.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response json(Object body, {int status = 200, String type = 'application/json; charset=utf-8'}) =>
    http.Response(body is String ? body : jsonEncode(body), status, headers: {'content-type': type});

Map<String, Object?> er(Map<String, num> rates, {int t = 1766534400}) => {'result': 'success', 'time_last_update_unix': t, 'rates': rates};
Map<String, Object?> fz(String base, Map<String, num> rates) => {'date': '2026-12-23', base.toLowerCase(): {for (final e in rates.entries) e.key.toLowerCase(): e.value}};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<Uri> calls;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
  });

  Future<ExchangeRateService> svc(http.Response Function(Uri) h) async => ExchangeRateService(
      http: SecureHttp(baseUrl: 'https://api.test', client: MockClient((r) async {
        calls.add(r.url);
        return h(r.url);
      })),
      prefs: await SharedPreferences.getInstance());

  group('ExchangeRateService', () {
    test('primary ok: direct rate, URL format, cached', () async {
      final s = await svc((_) => json(er({'USD': 0.00747})));
      final r = (await s.fetch('npr', 'usd'))!;
      expect(r.value, 0.00747);
      expect(r.stale, false);
      expect(r.source, 'Exchange Rate API');
      expect(r.asOf.toUtc(), DateTime.fromMillisecondsSinceEpoch(1766534400 * 1000, isUtc: true));
      expect(calls.single.toString(), 'https://open.er-api.com/v6/latest/NPR');
      expect((await SharedPreferences.getInstance()).getString('fx.rate.NPR.USD'), isNotNull);
    });

    test('primary fails -> fallback; URL format', () async {
      final s = await svc((u) => u.host == 'open.er-api.com' ? json('x', status: 500) : json(fz('npr', {'usd': 0.0075})));
      final r = (await s.fetch('NPR', 'USD'))!;
      expect(r.value, 0.0075);
      expect(r.source, 'fawazahmed0 currency-api');
      expect(calls.last.toString(), 'https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/npr.json');
    });

    test('both fail -> cached stale; nothing cached -> null', () async {
      var up = true;
      final s = await svc((_) => up ? json(er({'USD': 0.008})) : json('no', status: 503));
      expect((await s.fetch('NPR', 'USD'))!.stale, false);
      up = false;
      final r = (await s.fetch('NPR', 'USD'))!;
      expect(r.stale, true);
      expect(r.value, 0.008);
      expect(await s.fetch('NPR', 'EUR'), isNull);
    });

    test('cross rate through USD when the pair is missing from the base table', () async {
      final s = await svc((u) => u.path.endsWith('/NPR') ? json(er({'INR': 0})) : json(er({'NPR': 134.0, 'EUR': 0.85})));
      final r = (await s.fetch('NPR', 'EUR'))!;
      expect(r.value, closeTo(0.85 / 134.0, 1e-12));
      expect(calls.map((c) => c.path), ['/v6/latest/NPR', '/v6/latest/USD']);
    });

    test('malformed, non-json, huge, redirect and implausible answers are rejected (then null)', () async {
      final bad = <http.Response Function()>[
        () => json({'result': 'error'}),
        () => json('not json at all'),
        () => json(er({'USD': 0})),
        () => json(er({'USD': -1})),
        () => json(er({'USD': 1e9})),
        () => json(er({'USD': 1e-9})),
        () => json('{"result":"success","rates":{"USD":0.1}}', type: 'text/html'),
        () => json('{"pad":"${'a' * 600000}"}'),
        () => http.Response('', 302, headers: {'location': 'https://evil.test/'}),
      ];
      for (final b in bad) {
        final s = await svc((_) => b());
        expect(await s.fetch('NPR', 'USD'), isNull);
      }
      expect(calls.every((c) => SecureHttp.publicHosts.contains(c.host)), true);
    });

    test('same currency and bad codes are refused', () async {
      final s = await svc((_) => json(er({})));
      expect(() => s.fetch('NPR', 'npr'), throwsArgumentError);
      expect(() => s.fetch('NPR', '../x'), throwsArgumentError);
      expect(calls, isEmpty);
    });
  });

  group('SecureHttp.getPublicJson', () {
    final ok = Uri.parse('https://open.er-api.com/v6/latest/USD');
    SecureHttp h(http.Response Function(http.BaseRequest) f, {Duration? timeout}) =>
        SecureHttp(baseUrl: 'https://api.test', client: MockClient((r) async => f(r)));

    test('refuses http, other hosts, userinfo, odd ports; nothing is sent', () async {
      var sent = 0;
      final c = h((_) {
        sent++;
        return json({});
      });
      for (final u in ['http://open.er-api.com/x', 'https://evil.test/x', 'https://api.test/x', 'https://u:p@open.er-api.com/x', 'https://open.er-api.com:8443/x']) {
        await expectLater(c.getPublicJson(Uri.parse(u)), throwsA(isA<ApiException>()), reason: u);
      }
      expect(sent, 0);
    });

    test('never sends Authorization or cookies, never follows redirects', () async {
      late http.BaseRequest seen;
      final c = h((r) {
        seen = r;
        return json({'ok': 1});
      });
      expect(await c.getPublicJson(ok), {'ok': 1});
      expect(seen.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
      expect(seen.headers.keys.map((k) => k.toLowerCase()), isNot(contains('cookie')));
      expect(seen.followRedirects, false);
      await expectLater(h((_) => http.Response('', 301, headers: {'location': 'https://evil.test'})).getPublicJson(ok), throwsA(isA<ApiException>()));
    });

    test('oversized, non-json and non-200 bodies are refused', () async {
      await expectLater(h((_) => json('x' * (SecureHttp.publicMaxBytes + 1))).getPublicJson(ok), throwsA(isA<ApiException>()));
      await expectLater(h((_) => json('{}', type: 'text/plain')).getPublicJson(ok), throwsA(isA<ApiException>()));
      await expectLater(h((_) => json('nope')).getPublicJson(ok), throwsA(isA<ApiException>()));
      await expectLater(h((_) => json({}, status: 404)).getPublicJson(ok), throwsA(isA<ApiException>()));
    });
  });
}
