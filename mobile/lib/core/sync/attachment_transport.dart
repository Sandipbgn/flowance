import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../services/api_client.dart';

/// The binary half of attachment sync (metadata travels through /sync). Tests implement this with a fake.
abstract class AttachmentTransport {
  /// POST /attachments/:id with the raw bytes. Returns normally for 200/201 (a repeat is a 200). Throws [ApiException].
  Future<void> upload(String id, Uint8List bytes, String sha256);

  /// GET /attachments/:id/file. Throws [ApiException] (404 = not on the server (yet)).
  Future<Uint8List> download(String id);
}

class ApiAttachmentTransport implements AttachmentTransport {
  final ApiClient api;
  ApiAttachmentTransport(this.api);

  Future<List<int>> _send(String method, String path, {Uint8List? body, Map<String, String>? headers}) async {
    final auth = api.auth;
    Future<http.Response> once() => auth.http.send(method, path,
        bodyBytes: body, headers: headers, token: auth.token, timeout: const Duration(seconds: 60));
    final used = auth.token;
    var res = await once();
    if (res.statusCode == 401 && await auth.refreshSession(staleToken: used)) res = await once();
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final ra = int.tryParse(res.headers['retry-after'] ?? '');
      throw ApiException(res.statusCode, 'Request failed (${res.statusCode})', retryAfter: ra == null ? null : Duration(seconds: ra));
    }
    return res.bodyBytes;
  }

  @override
  Future<void> upload(String id, Uint8List bytes, String sha256) =>
      _send('POST', '/attachments/$id', body: bytes, headers: {'Content-Type': 'application/octet-stream', 'X-Content-SHA256': sha256});

  @override
  Future<Uint8List> download(String id) async => Uint8List.fromList(await _send('GET', '/attachments/$id/file'));
}
