import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/services/api_client.dart' show ApiException;
import '../../core/services/finance_api.dart';
import '../../core/services/sync_service.dart';
import '../../widgets/ui.dart';
import 'account_actions.dart';

/// Best-effort readable name from a user agent (the raw string is unreadable).
String deviceLabel(String? ua) {
  final s = (ua ?? '').toLowerCase();
  if (s.contains('android')) return 'Android phone';
  if (s.contains('iphone') || s.contains('ipad') || s.contains('ios')) return 'iPhone or iPad';
  if (s.contains('dart') || s.contains('flowance')) return 'Flowance app';
  if (s.contains('mozilla') || s.contains('chrome') || s.contains('safari')) return 'Web browser';
  return 'Unknown device';
}

String lastUsedLabel(DateTime? t, DateTime now) {
  if (t == null) return 'Last used: unknown';
  final m = now.difference(t).inMinutes;
  if (m < 2) return 'Active just now';
  if (m < 60) return 'Last used $m minutes ago';
  if (m < 60 * 24) return 'Last used ${m ~/ 60} hour${m ~/ 60 == 1 ? '' : 's'} ago';
  final d = m ~/ (60 * 24);
  return 'Last used $d day${d == 1 ? '' : 's'} ago';
}

class SignedInDevicesScreen extends StatefulWidget {
  const SignedInDevicesScreen({super.key});
  @override
  State<SignedInDevicesScreen> createState() => _SignedInDevicesScreenState();
}

class _SignedInDevicesScreenState extends State<SignedInDevicesScreen> {
  List<Json>? _items;
  String? _error;
  bool _offline = false, _loading = true, _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _fail(Object e) {
    _offline = e is! ApiException;
    _error = e is ApiException ? e.message : null;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _offline = false;
    });
    try {
      final list = await context.read<FinanceApi>().sessions().timeout(const Duration(seconds: 15));
      if (mounted) setState(() => _items = list);
    } catch (e) {
      if (mounted) setState(() => _fail(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _revoke(Json s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Sign out this device?'),
        content: Text('${deviceLabel('${s['userAgent'] ?? ''}')} will be signed out and must log in again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Sign out device', style: TextStyle(color: AppTheme.money(c, income: false)))),
        ],
      ),
    );
    if (ok != true || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      await context.read<FinanceApi>().revokeSession('${s['id']}').timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() => _items = [for (final i in _items!) if (i['id'] != s['id']) i]);
      _toast('Device signed out');
    } catch (e) {
      if (mounted) _toast(e is ApiException ? e.message : 'You are offline. Connect to the internet to sign out a device.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logoutAll() async {
    final unsynced = () {
      try {
        final st = context.read<SyncEngine>().status.value;
        return st.pending + st.failed;
      } catch (_) {
        return 0;
      }
    }();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Sign out everywhere?'),
        content: Text('Every device, including this one, will be signed out. Your data stays safe on the server.'
            '${unsynced > 0 ? '\n\n$unsynced change${unsynced == 1 ? ' has' : 's have'} not synced and will be lost on this phone.' : ''}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Sign out everywhere', style: TextStyle(color: AppTheme.money(c, income: false)))),
        ],
      ),
    );
    if (ok != true || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      await context.read<FinanceApi>().logoutAll().timeout(const Duration(seconds: 15));
      if (!mounted) return;
      await wipeAndGoToLogin(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(e is ApiException ? e.message : 'You are offline. Connect to the internet to sign out everywhere.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = _items;
    Widget body;
    if (_loading && items == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (items == null) {
      body = _Message(
        icon: _offline ? Icons.cloud_off : Icons.error_outline,
        text: _offline ? 'You are offline. Connect to the internet to see where you are signed in.' : (_error ?? 'Could not load your devices.'),
        onRetry: _load,
      );
    } else if (items.isEmpty) {
      body = _Message(icon: Icons.devices, text: 'No active devices found.', onRetry: _load);
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          Text('These devices are signed in to your account. Sign out any you do not recognise.', style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          for (final s in items) ...[_tile(s, theme), const SizedBox(height: 10)],
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _busy ? null : _logoutAll,
            icon: const Icon(Icons.logout),
            label: const Text('Sign out everywhere'),
            style: OutlinedButton.styleFrom(foregroundColor: AppTheme.money(context, income: false)),
          ),
        ]),
      );
    }
    return Scaffold(appBar: AppBar(title: const Text('Signed-in devices')), body: body);
  }

  Widget _tile(Json s, ThemeData theme) {
    final current = s['current'] == true;
    final ip = '${s['ip'] ?? ''}'.trim();
    final last = DateTime.tryParse('${s['lastUsedAt']}');
    return FlowCard(
      key: ValueKey('device_${s['id']}'),
      child: Row(children: [
        IconTile(icon: deviceLabel('${s['userAgent'] ?? ''}').contains('Web') ? Icons.language : Icons.smartphone, color: AppTheme.indigo),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(deviceLabel('${s['userAgent'] ?? ''}'), maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
            Text(lastUsedLabel(last?.toLocal(), DateTime.now()), style: theme.textTheme.bodySmall),
            if (ip.isNotEmpty) Text('IP ${ip.replaceFirst('::ffff:', '')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
            if (current)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: AppTheme.indigo.withOpacity(0.14), borderRadius: BorderRadius.circular(8)),
                  child: const Text('This device', style: TextStyle(color: AppTheme.indigo, fontWeight: FontWeight.w700, fontSize: 12)),
                ),
              ),
          ]),
        ),
        if (!current)
          IconButton(
            tooltip: 'Sign out this device',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: Icon(Icons.logout, color: AppTheme.money(context, income: false)),
            onPressed: _busy ? null : () => _revoke(s),
          ),
      ]),
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;
  final VoidCallback onRetry;
  const _Message({required this.icon, required this.text, required this.onRetry});
  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 52, color: AppTheme.sub(context)),
            const SizedBox(height: 14),
            Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ]),
        ),
      );
}
