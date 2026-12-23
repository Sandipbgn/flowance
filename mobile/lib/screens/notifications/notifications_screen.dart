import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/api_client.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/notification_cache.dart';
import '../../core/services/preferences_service.dart';
import '../../widgets/ui.dart';

bool isToday(DateTime? d, DateTime now) => d != null && d.year == now.year && d.month == now.month && d.day == now.day;

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<Json> _items = [];
  final Set<String> _dismissed = {}; // hidden on this device only; the server has no delete
  bool _loading = true;
  bool _markingAll = false;
  String? _error;
  DateTime? _asOf; // when the shown list was fetched
  bool _offline = false; // the shown list is the saved copy

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Sends read-marks queued while offline. A 4xx means the server will never accept it, so it is dropped.
  Future<void> _flushPending(FinanceApi api) async {
    final p = await NotificationCache.pending();
    if (p.isEmpty) return;
    final sent = <String>{};
    Future<void> send(Future<void> Function() f, Iterable<String> ids) async {
      try {
        await f();
        sent.addAll(ids);
      } on ApiException catch (e) {
        if (e.status < 400 || e.status >= 500 || e.status == 429) rethrow;
        sent.addAll(ids);
      }
    }

    try {
      if (p.contains('*')) {
        await send(api.markAllNotificationsRead, p);
      } else {
        for (final id in p) {
          await send(() => api.markNotificationRead(id), [id]);
        }
      }
    } finally {
      await NotificationCache.clearPending(sent);
    }
  }

  /// Shows the saved copy at once (works offline), then refreshes from the server when reachable.
  Future<void> _load() async {
    final api = context.read<FinanceApi>();
    setState(() {
      _loading = _items.isEmpty;
      _error = null;
    });
    if (_items.isEmpty) {
      final c = await NotificationCache.load();
      if (!mounted) return;
      if (c.items.isNotEmpty) {
        setState(() {
          _items = c.items;
          _asOf = c.asOf;
          _offline = true;
          _loading = false;
        });
      }
    }
    try {
      await _flushPending(api);
      final items = await api.notifications();
      final now = DateTime.now();
      await NotificationCache.save(items, now);
      if (!mounted) return;
      setState(() {
        _items = items;
        _asOf = now;
        _offline = false;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _offline = _items.isNotEmpty;
        _error = e is ApiException ? e.message : 'Could not load notifications. You may be offline; retry when you are connected.';
        _loading = false;
      });
    }
  }

  List<Json> get _shown => _items.where((n) => !_dismissed.contains('${n['id']}')).toList();
  bool get _hasUnread => _shown.any((n) => n['readAt'] == null);

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _persist() async {
    if (_asOf != null) await NotificationCache.save(_items, _asOf!);
  }

  /// Shows "read" at once and keeps it in the saved copy. If the server cannot be reached the mark is
  /// queued and sent on the next successful load.
  Future<void> _markAllRead() async {
    if (_markingAll || !_hasUnread) return;
    setState(() => _markingAll = true);
    final api = context.read<FinanceApi>();
    final now = DateTime.now().toIso8601String();
    setState(() {
      for (final n in _items) {
        n['readAt'] ??= now;
      }
    });
    await _persist();
    try {
      await api.markAllNotificationsRead();
    } catch (_) {
      await NotificationCache.queueRead(['*']);
      if (mounted) _toast('Marked as read on this phone. It will be sent when you are back online.');
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  Future<void> _markRead(Json n) async {
    if (n['readAt'] != null) return;
    final id = '${n['id']}';
    final api = context.read<FinanceApi>();
    setState(() => n['readAt'] = DateTime.now().toIso8601String());
    await _persist();
    try {
      await api.markNotificationRead(id);
    } catch (_) {
      await NotificationCache.queueRead([id]);
    }
  }

  void _open(Json n) {
    _markRead(n);
    final type = '${n['type']}';
    if (type.startsWith('budget')) Navigator.of(context).pushNamed(AppRoutes.budget);
  }

  bool _opens(Json n) => '${n['type']}'.startsWith('budget');

  void _dismiss(Json n) {
    final id = '${n['id']}';
    _markRead(n);
    setState(() => _dismissed.add(id));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('Notification removed from this device'),
        action: SnackBarAction(label: 'Undo', onPressed: () => setState(() => _dismissed.remove(id))),
      ));
  }

  Color _color(String? severity) => switch (severity) {
        'critical' => AppTheme.money(context, income: false),
        'warning' => AppTheme.warningColor,
        _ => AppTheme.indigo,
      };

  IconData _icon(String? type, String? severity) => switch (type) {
        'budget_exceeded' => Icons.error_outline,
        'budget_near_limit' => Icons.warning_amber_rounded,
        'summary_reminder' => Icons.summarize_outlined,
        _ => severity == 'critical'
            ? Icons.error_outline
            : severity == 'warning'
                ? Icons.warning_amber_rounded
                : Icons.notifications_outlined,
      };

  String _label(String? type) => switch (type) {
        'budget_exceeded' => 'Budget exceeded',
        'budget_near_limit' => 'Budget near limit',
        'summary_reminder' => 'Summary reminder',
        _ => (type == null || type.isEmpty)
            ? 'Notification'
            : type.split('_').where((w) => w.isNotEmpty).map((w) => '${w[0].toUpperCase()}${w.substring(1)}').join(' '),
      };

  String _when(DateTime? d, PreferencesService prefs) {
    if (d == null) return '';
    final diff = DateTime.now().difference(d);
    if (!diff.isNegative) {
      if (diff.inSeconds < 60) return 'Just now';
      if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
      if (diff.inHours < 24) return '${diff.inHours}h ago';
      if (diff.inDays < 7) return '${diff.inDays}d ago';
    }
    return prefs.formatDate(d);
  }

  DateTime? _created(Json n) => DateTime.tryParse('${n['createdAt']}')?.toLocal();

  Widget _tile(Json n, PreferencesService prefs) {
    final t = Theme.of(context).textTheme;
    final unread = n['readAt'] == null;
    final type = n['type']?.toString();
    final when = _when(_created(n), prefs);
    return Dismissible(
      key: ValueKey('n-${n['id']}'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => _dismiss(n),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(color: AppTheme.sub(context).withOpacity(0.15), borderRadius: BorderRadius.circular(20)),
        child: Icon(Icons.close, color: AppTheme.sub(context)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: FlowCard(
          padding: const EdgeInsets.all(14),
          onTap: () => _open(n),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(icon: _icon(type, n['severity']?.toString()), color: _color(n['severity']?.toString())),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(_label(type),
                        style: t.bodyMedium?.copyWith(fontWeight: unread ? FontWeight.w800 : FontWeight.w600)),
                  ),
                  if (when.isNotEmpty) Text(when, style: t.bodySmall),
                ]),
                const SizedBox(height: 4),
                Text('${n['message'] ?? ''}',
                    style: t.bodyMedium?.copyWith(
                        fontWeight: unread ? FontWeight.w700 : FontWeight.w400, color: unread ? null : AppTheme.sub(context))),
                if (_opens(n))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('View budgets', style: t.bodySmall?.copyWith(color: AppTheme.indigo, fontWeight: FontWeight.w700)),
                  ),
              ]),
            ),
            if (unread)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 6),
                child: Semantics(
                  label: 'Unread',
                  child: Container(
                      key: const ValueKey('unread-dot'),
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(color: AppTheme.indigo, shape: BoxShape.circle)),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _caption(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Text(s, style: Theme.of(context).textTheme.titleSmall),
      );

  Widget _info(IconData icon, String title, String? body, {bool retry = false}) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(32),
        children: [
          const SizedBox(height: 80),
          Icon(icon, size: 60, color: AppTheme.sub(context)),
          const SizedBox(height: 16),
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          if (body != null) ...[
            const SizedBox(height: 8),
            Text(body, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          ],
          if (retry) ...[
            const SizedBox(height: 16),
            Center(child: ElevatedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Retry'))),
          ],
        ],
      );

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final shown = _shown;
    Widget body;
    if (_loading && _items.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null && _items.isEmpty) {
      body = _info(Icons.cloud_off, 'Notifications need a connection', _error!, retry: true);
    } else if (shown.isEmpty) {
      body = _info(Icons.notifications_none, 'You are all caught up', 'Budget alerts and summaries will show up here.');
    } else {
      final now = DateTime.now();
      final today = shown.where((n) => isToday(_created(n), now)).toList();
      final earlier = shown.where((n) => !isToday(_created(n), now)).toList();
      body = ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          if (_offline && _asOf != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('Offline · saved copy as of ${prefs.formatDate(_asOf!)} ${TimeOfDay.fromDateTime(_asOf!).format(context)}',
                  key: const ValueKey('as-of'), style: Theme.of(context).textTheme.bodySmall),
            ),
          if (today.isNotEmpty) ...[_caption('Today'), for (final n in today) _tile(n, prefs)],
          if (earlier.isNotEmpty) ...[_caption('Earlier'), for (final n in earlier) _tile(n, prefs)],
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          TextButton(
            onPressed: (_hasUnread && !_markingAll) ? _markAllRead : null,
            style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
            child: _markingAll
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Mark all read'),
          ),
        ],
      ),
      body: RefreshIndicator(onRefresh: _load, child: body),
    );
  }
}
