import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';

class ApiException implements Exception {
  final int status;
  final String message;

  /// Server's `Retry-After` (seconds) when it sent one.
  final Duration? retryAfter;

  /// Machine-readable `code` of the server's error body (e.g. `VOICE_DISABLED`), when there is one.
  final String? code;
  ApiException(this.status, this.message, {this.retryAfter, this.code});
  @override
  String toString() => 'ApiException($status): $message';
}

/// The only code that talks to `package:http`. Every request goes to `baseUrl + path`, never
/// anywhere else; https is mandatory in release builds; redirects are refused (so a bearer token
/// can never be forwarded to another host); every request has a timeout. Nothing is logged.
class SecureHttp {
  SecureHttp({http.Client? client, String? baseUrl, bool? releaseMode, this.timeout = const Duration(seconds: ApiConstants.receiveTimeout)})
      : _clientOrNull = client,
        _base = Uri.parse(baseUrl ?? ApiConstants.baseUrl) {
    if ((releaseMode ?? kReleaseMode) && _base.scheme != 'https') {
      throw StateError('Refusing to run a release build against a non-https API URL. Build with --dart-define=API_BASE_URL=https://...');
    }
    if (!_base.hasAuthority || (_base.scheme != 'https' && _base.scheme != 'http')) {
      throw StateError('Invalid API base URL');
    }
  }

  final http.Client? _clientOrNull;
  late final http.Client _client = _clientOrNull ?? http.Client(); // lazy: nothing is opened until the first request
  final Uri _base;
  final Duration timeout;

  Future<http.Response> send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? headers,
    String? body,
    List<int>? bodyBytes, // raw payload (attachment upload); the caller sets Content-Type in [headers]
    String? token,
    Duration? timeout,
    Future<void>? abort, // completes = cancel this request now (voice upload); the send then throws a ClientException
  }) async {
    if (!path.startsWith('/')) throw ArgumentError('path must start with /');
    final uri = Uri.parse('${_base.toString().replaceAll(RegExp(r'/+$'), '')}$path')
        .replace(queryParameters: query == null || query.isEmpty ? null : query);
    if (uri.scheme != _base.scheme || uri.host != _base.host || uri.port != _base.port || uri.userInfo.isNotEmpty) {
      throw StateError('Request would leave the configured API host');
    }
    final http.Request req = abort == null ? http.Request(method, uri) : http.AbortableRequest(method, uri, abortTrigger: abort);
    req
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
        ...?headers,
        if (token != null) 'Authorization': 'Bearer $token',
      });
    if (body != null) req.body = body;
    if (bodyBytes != null) req.bodyBytes = bodyBytes;
    final res = await Future(() async => http.Response.fromStream(await _client.send(req))).timeout(timeout ?? this.timeout);
    if (res.statusCode >= 300 && res.statusCode < 400 && res.statusCode != 304) {
      throw ApiException(res.statusCode, 'Unexpected redirect refused');
    }
    return res;
  }

  /// The only hosts [getPublicJson] may contact (public exchange-rate data, see decisions/phase4-currency.md).
  static const publicHosts = {'open.er-api.com', 'cdn.jsdelivr.net'};
  static const publicMaxBytes = 512 * 1024;

  /// GET of public, non-personal JSON from an allow-listed host. https only (also in debug), no Authorization, no cookies,
  /// no custom headers, no redirects, 8 s timeout for the whole download, body capped at [publicMaxBytes], JSON only.
  /// Throws [ApiException] (status 0 = not an HTTP failure). Never logs; error messages carry no URL or body.
  Future<Object?> getPublicJson(Uri uri) async {
    if (uri.scheme != 'https' || !publicHosts.contains(uri.host) || uri.userInfo.isNotEmpty || (uri.hasPort && uri.port != 443)) {
      throw ApiException(0, 'Public request refused');
    }
    final req = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json';
    return Future(() async {
      final res = await _client.send(req);
      if (res.statusCode >= 300 && res.statusCode < 400) throw ApiException(res.statusCode, 'Unexpected redirect refused');
      if (res.statusCode != 200) throw ApiException(res.statusCode, 'Request failed');
      if (!(res.headers['content-type'] ?? '').toLowerCase().contains('json')) throw ApiException(0, 'Not JSON');
      if ((res.contentLength ?? 0) > publicMaxBytes) throw ApiException(0, 'Response too large');
      final bytes = <int>[];
      await for (final chunk in res.stream) {
        bytes.addAll(chunk);
        if (bytes.length > publicMaxBytes) throw ApiException(0, 'Response too large');
      }
      try {
        return jsonDecode(utf8.decode(bytes));
      } on FormatException {
        throw ApiException(0, 'Not JSON');
      }
    }).timeout(const Duration(seconds: 8));
  }
}
