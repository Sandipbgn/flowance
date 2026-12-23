import '../json_safe.dart';
import '../services/api_client.dart';

/// The two server calls of the wire contract (OFFLINE_FIRST.md). Tests implement this with a fake server.
abstract class SyncTransport {
  Future<Json> pull(int since, int limit);
  Future<Json> push(List<Json> ops);
}

class ApiSyncTransport implements SyncTransport {
  final ApiClient api;
  ApiSyncTransport(this.api);

  Json _obj(dynamic v) => jObj(v) ?? (throw ApiException(0, 'Unexpected response from server'));

  @override
  Future<Json> pull(int since, int limit) async =>
      _obj(await api.get('/sync/pull', query: {'since': '$since', 'limit': '$limit'}));

  @override
  Future<Json> push(List<Json> ops) async => _obj(await api.post('/sync/push', {'ops': ops}));
}
