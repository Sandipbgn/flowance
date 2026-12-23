import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../json_safe.dart';

/// Last fetched notifications plus read-state changes made while offline.
/// Notifications are server-generated, so this is a cache, not a synced table (D15):
/// the list opens offline with an "as of" time, and "mark read" is queued and sent when the server is reachable.
class NotificationCache {
  static const _listKey = 'notifications_cache';
  static const _pendingKey = 'notifications_pending_read';

  static Future<({List<Json> items, DateTime? asOf})> load() async {
    final p = await SharedPreferences.getInstance();
    try {
      final m = json.decode(p.getString(_listKey) ?? '{}');
      if (m is Map) return (items: jList(m['items']), asOf: DateTime.tryParse('${m['asOf']}'));
    } catch (_) {}
    return (items: <Json>[], asOf: null);
  }

  static Future<void> save(List<Json> items, DateTime asOf) async =>
      (await SharedPreferences.getInstance()).setString(_listKey, json.encode({'asOf': asOf.toIso8601String(), 'items': items}));

  /// Ids whose "read" has not reached the server yet; the entry `*` means "mark all".
  static Future<Set<String>> pending() async =>
      ((await SharedPreferences.getInstance()).getStringList(_pendingKey) ?? const <String>[]).toSet();

  static Future<void> queueRead(Iterable<String> ids) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_pendingKey, {...?p.getStringList(_pendingKey), ...ids}.toList());
  }

  static Future<void> clearPending(Set<String> sent) async {
    final p = await SharedPreferences.getInstance();
    final left = (p.getStringList(_pendingKey) ?? const <String>[]).where((e) => !sent.contains(e)).toList();
    left.isEmpty ? await p.remove(_pendingKey) : await p.setStringList(_pendingKey, left);
  }

  static Future<void> clear() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_listKey);
    await p.remove(_pendingKey);
  }
}
