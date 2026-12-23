import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'auth_service.dart';
import 'secure_http.dart';

export 'secure_http.dart' show ApiException;

/// Authenticated JSON client. Callers just call get/post/put/delete; this class handles:
/// - the bearer token (only ever sent to the configured host, see [SecureHttp]);
/// - `Idempotency-Key` (one UUID v4 per logical call, reused on the retry, so the server can
///   replay instead of duplicating);
/// - ONE retry on network error / 5xx / 429, with backoff + jitter and `Retry-After`;
/// - a 401 -> single-flight token refresh -> replay once (a second 401 ends the session).
/// Throws [ApiException] for non-2xx responses.
class ApiClient {
  final AuthService auth;
  final SecureHttp _http;
  final Future<void> Function(Duration) _sleep;
  final Random _random;
  static const _uuid = Uuid();
  static const maxRetryAfter = Duration(seconds: 5);

  ApiClient(this.auth, {SecureHttp? http, Future<void> Function(Duration)? sleep, Random? random})
      : _http = http ?? auth.http,
        _sleep = sleep ?? Future.delayed,
        _random = random ?? Random();

  Duration _backoff(http.Response? res) {
    final ra = int.tryParse(res?.headers['retry-after'] ?? '');
    if (ra != null && ra >= 0) return Duration(seconds: ra);
    return Duration(milliseconds: 300 + _random.nextInt(250));
  }

  Future<http.Response> _send(String method, String path, Map<String, String>? query, String? body, String? key) async {
    for (var attempt = 0;; attempt++) {
      http.Response res;
      try {
        res = await _http.send(method, path,
            query: query, body: body, token: auth.token, headers: {if (key != null) 'Idempotency-Key': key});
      } on ApiException {
        rethrow;
      } on StateError {
        rethrow;
      } catch (_) {
        // SocketException, TimeoutException, ClientException: network trouble.
        if (attempt == 0) {
          await _sleep(_backoff(null));
          continue;
        }
        rethrow;
      }
      if (attempt == 0 && (res.statusCode >= 500 || res.statusCode == 429)) {
        final wait = _backoff(res);
        if (wait <= maxRetryAfter) {
          await _sleep(wait);
          continue;
        }
      }
      return res;
    }
  }

  Future<dynamic> request(String method, String path, {Map<String, String>? query, Object? body}) async {
    final encoded = body == null ? null : jsonEncode(body);
    final key = method == 'GET' ? null : _uuid.v4(); // once per logical call, reused by every resend
    final usedToken = auth.token;
    var res = await _send(method, path, query, encoded, key);
    if (res.statusCode == 401 && await auth.refreshSession(staleToken: usedToken)) {
      res = await _send(method, path, query, encoded, key);
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      var message = 'Request failed (${res.statusCode})';
      try {
        final m = (jsonDecode(res.body) as Map)['message'];
        if (m != null) message = m is List ? m.join(', ') : '$m';
      } catch (_) {}
      final ra = int.tryParse(res.headers['retry-after'] ?? '');
      throw ApiException(res.statusCode, message, retryAfter: ra != null && ra >= 0 ? Duration(seconds: ra) : null);
    }
    if (res.body.isEmpty) return null;
    try {
      return jsonDecode(res.body);
    } on FormatException {
      throw ApiException(res.statusCode, 'Unexpected response from server');
    }
  }

  Future<dynamic> get(String path, {Map<String, String>? query}) => request('GET', path, query: query);
  Future<dynamic> post(String path, Object body) => request('POST', path, body: body);
  Future<dynamic> put(String path, [Object? body]) => request('PUT', path, body: body);
  Future<dynamic> delete(String path) => request('DELETE', path);
}
