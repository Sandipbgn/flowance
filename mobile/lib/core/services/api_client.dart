import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;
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
    return _decode(res);
  }

  dynamic _decode(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      var message = 'Request failed (${res.statusCode})';
      String? code;
      try {
        final body = jsonDecode(res.body) as Map;
        final m = body['message'];
        if (m != null) message = m is List ? m.join(', ') : '$m';
        if (body['code'] is String) code = body['code'] as String;
      } catch (_) {}
      final ra = int.tryParse(res.headers['retry-after'] ?? '');
      throw ApiException(res.statusCode, message, retryAfter: ra != null && ra >= 0 ? Duration(seconds: ra) : null, code: code);
    }
    if (res.body.isEmpty) return null;
    try {
      return jsonDecode(res.body);
    } on FormatException {
      throw ApiException(res.statusCode, 'Unexpected response from server');
    }
  }

  /// multipart/form-data POST: text [fields] and one file. NOT retried automatically (a voice upload is slow and costs
  /// money on the server; the user retries), but a 401 still refreshes the session once and replays. One Idempotency-Key
  /// per call. [abort] completing cancels the transfer. The body never leaves memory except to the configured host.
  Future<dynamic> postMultipart(
    String path, {
    required Map<String, String> fields,
    required String fileField,
    required String fileName,
    required String contentType,
    required List<int> bytes,
    Duration timeout = const Duration(seconds: 90),
    Future<void>? abort,
  }) async {
    final boundary = 'flowance-${_uuid.v4()}';
    final body = BytesBuilder(copy: false);
    void text(String s) => body.add(utf8.encode(s));
    for (final e in fields.entries) {
      text('--$boundary\r\nContent-Disposition: form-data; name="${e.key}"\r\n\r\n${e.value}\r\n');
    }
    text('--$boundary\r\nContent-Disposition: form-data; name="$fileField"; filename="$fileName"\r\nContent-Type: $contentType\r\n\r\n');
    body.add(bytes);
    text('\r\n--$boundary--\r\n');
    final payload = body.takeBytes();
    final key = _uuid.v4();
    Future<http.Response> go() => _http.send('POST', path,
        bodyBytes: payload,
        token: auth.token,
        timeout: timeout,
        abort: abort,
        headers: {'Content-Type': 'multipart/form-data; boundary=$boundary', 'Idempotency-Key': key});
    final usedToken = auth.token;
    var res = await go();
    if (res.statusCode == 401 && await auth.refreshSession(staleToken: usedToken)) res = await go();
    return _decode(res);
  }

  Future<dynamic> get(String path, {Map<String, String>? query}) => request('GET', path, query: query);
  Future<dynamic> post(String path, Object body) => request('POST', path, body: body);
  Future<dynamic> put(String path, [Object? body]) => request('PUT', path, body: body);
  Future<dynamic> delete(String path) => request('DELETE', path);
}
