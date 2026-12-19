import 'dart:convert';
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';
import 'auth_service.dart';

class ApiException implements Exception {
  final int status;
  final String message;
  ApiException(this.status, this.message);
  @override
  String toString() => 'ApiException($status): $message';
}

/// Authenticated JSON client. Adds the bearer token and, on a 401, refreshes
/// the session once and retries. Throws [ApiException] for non-2xx responses.
class ApiClient {
  final AuthService auth;
  ApiClient(this.auth);

  Future<http.Response> _send(
      String method, String path, Map<String, String>? query, Object? body) {
    final uri = Uri.parse('${ApiConstants.baseUrl}$path')
        .replace(queryParameters: query?.isEmpty ?? true ? null : query);
    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (auth.token != null) 'Authorization': 'Bearer ${auth.token}',
    };
    final encoded = body == null ? null : jsonEncode(body);
    final timeout = const Duration(seconds: ApiConstants.receiveTimeout);
    switch (method) {
      case 'POST':
        return http.post(uri, headers: headers, body: encoded).timeout(timeout);
      case 'PUT':
        return http.put(uri, headers: headers, body: encoded).timeout(timeout);
      case 'DELETE':
        return http.delete(uri, headers: headers, body: encoded).timeout(timeout);
      default:
        return http.get(uri, headers: headers).timeout(timeout);
    }
  }

  Future<dynamic> request(String method, String path,
      {Map<String, String>? query, Object? body}) async {
    var res = await _send(method, path, query, body);
    if (res.statusCode == 401 && await auth.refreshSession()) {
      res = await _send(method, path, query, body);
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      var message = 'Request failed (${res.statusCode})';
      try {
        final m = jsonDecode(res.body)['message'];
        message = m is List ? m.join(', ') : '$m';
      } catch (_) {}
      throw ApiException(res.statusCode, message);
    }
    return res.body.isEmpty ? null : jsonDecode(res.body);
  }

  Future<dynamic> get(String path, {Map<String, String>? query}) =>
      request('GET', path, query: query);
  Future<dynamic> post(String path, Object body) =>
      request('POST', path, body: body);
  Future<dynamic> put(String path, [Object? body]) =>
      request('PUT', path, body: body);
  Future<dynamic> delete(String path) => request('DELETE', path);
}
