import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';

class ApiException implements Exception {
  final int status;
  final String message;

  /// Server's `Retry-After` (seconds) when it sent one.
  final Duration? retryAfter;
  ApiException(this.status, this.message, {this.retryAfter});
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
  }) async {
    if (!path.startsWith('/')) throw ArgumentError('path must start with /');
    final uri = Uri.parse('${_base.toString().replaceAll(RegExp(r'/+$'), '')}$path')
        .replace(queryParameters: query == null || query.isEmpty ? null : query);
    if (uri.scheme != _base.scheme || uri.host != _base.host || uri.port != _base.port || uri.userInfo.isNotEmpty) {
      throw StateError('Request would leave the configured API host');
    }
    final req = http.Request(method, uri)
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
}
