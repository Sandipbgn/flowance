import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/services/preferences_service.dart';
import '../../core/sync/outbox.dart';
import '../../core/sync/sync_engine.dart';
import '../../widgets/ui.dart';

// ---- pure helpers (unit tested) ----

String _ago(DateTime t, DateTime now) {
  final d = now.difference(t);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return DateFormat('d MMM, HH:mm').format(t.toLocal());
}

/// One line for the Settings row and the screen header.
String syncSubtitle(SyncStatus s, {DateTime? now}) {
  if (s.failed > 0) return '${s.failed} need${s.failed == 1 ? 's' : ''} attention';
  if (s.state == SyncState.syncing) return 'Syncing…';
  if (s.state == SyncState.offline) return s.pending > 0 ? 'Offline · ${s.pending} waiting' : 'Offline';
  if (s.state == SyncState.paused) return 'Paused · will retry';
  if (s.pending > 0) return '${s.pending} waiting to sync';
  final t = s.lastSyncedAt;
  return t == null ? 'Not synced yet' : 'Synced ${_ago(t, now ?? DateTime.now())}';
}

String _name(Map<String, dynamic>? p, String key) => '${p?[key] ?? ''}'.trim();

/// Plain-language name of a queued change, e.g. "Expense Rs 500 on 12 Dec".
String opTitle(OutboxOp op, {required String Function(num) money, required String Function(DateTime) day}) {
  final p = op.payload;
  final verb = switch (op.op) { 'delete' => 'Delete ', 'update' => 'Edit ', _ => '' };
  String cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  String label(String noun) => op.op == 'delete' ? '$verb$noun' : cap('$verb$noun'.trim());
  String tx(String noun) {
    if (op.op == 'delete' || p == null) return label(noun);
    final amount = p['amount'] is num ? ' ${money(p['amount'] as num)}' : '';
    final d = DateTime.tryParse('${p['date']}');
    return '${label(noun)}$amount${d == null ? '' : ' on ${day(d)}'}';
  }

  String named(String noun) {
    final n = _name(p, 'name');
    return n.isEmpty || op.op == 'delete' ? label(noun) : '${label(noun)} "$n"';
  }

  switch (op.entity) {
    case 'expense':
      return tx('expense');
    case 'income':
      return tx('income');
    case 'transfer':
      return tx('transfer');
    case 'account':
      return named('account');
    case 'goal':
      return named('saving goal');
    case 'category':
      return named('category');
    case 'paymentMethod':
      return named('payment method');
    case 'attachment':
      return label('photo');
    case 'budget':
      if (op.op == 'delete' || p == null) return label('budget');
      final m = p['month'] is int ? DateFormat('MMM').format(DateTime(2000, p['month'] as int)) : '';
      return '${label('budget')} ${_name(p, 'category')} $m ${p['year'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
  return label(op.entity);
}

/// Human reason for a rejected change.
String failureReason(OutboxOp op) {
  final p = op.payload;
  final name = _name(p, 'name').isNotEmpty ? _name(p, 'name') : _name(p, 'category');
  return switch (op.errorCode) {
    'NAME_TAKEN' => name.isEmpty ? 'You already have one with this name' : 'You already have one named "$name"',
    'PERIOD_TAKEN' => 'You already have a budget for this category and month',
    'UNKNOWN_ACCOUNT' => 'The account was deleted or not synced',
    'ACCOUNT_HAS_HISTORY' => 'This account has transactions, so it cannot be deleted. Archive it instead.',
    'ID_TAKEN' => 'This item could not be saved (its ID is already in use)',
    'DELETED' => 'This was deleted on another device',
    'VALIDATION' => 'The server did not accept these details${(op.errorMessage ?? '').isEmpty ? '' : ': ${op.errorMessage}'}',
    _ => (op.errorMessage ?? '').isEmpty ? 'The server could not apply this change' : op.errorMessage!,
  };
}

/// What discarding does on this phone, for the confirmation dialog.
String discardExplanation(OutboxOp op) => switch (op.op) {
      'create' => 'The item will be removed from this phone and never sent.',
      'delete' => 'The item will come back on this phone, as it is on the server.',
      _ => 'Your edit is undone on this phone and the item returns to the version on the server.',
    };

// ---- screen ----

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  late final SyncEngine _engine = context.read<SyncEngine>();
  List<OutboxOp> _failed = [];

  @override
  void initState() {
    super.initState();
    _engine.status.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    _engine.status.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final f = await _engine.failedOps();
    if (mounted) setState(() => _failed = f);
  }

  Future<void> _discard(OutboxOp op, String title) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard this change?'),
        content: Text('$title\n\n${discardExplanation(op)}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Discard', style: TextStyle(color: AppTheme.money(c, income: false)))),
        ],
      ),
    );
    if (ok == true) await _engine.discard(op.opId);
  }

  Widget _tile(OutboxOp op, PreferencesService prefs) {
    final t = Theme.of(context).textTheme;
    final title = opTitle(op, money: prefs.formatMoney, day: (d) => DateFormat('d MMM').format(d));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: t.titleMedium),
        const SizedBox(height: 2),
        Text(failureReason(op), style: t.bodySmall?.copyWith(color: AppTheme.money(context, income: false))),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(onPressed: () => _discard(op, title), child: const Text('Discard')),
          TextButton(onPressed: () => _engine.retry(op.opId), child: const Text('Retry')),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Sync')),
      body: ValueListenableBuilder<SyncStatus>(
        valueListenable: _engine.status,
        builder: (context, s, _) {
          final syncing = s.state == SyncState.syncing;
          final last = s.lastSyncedAt;
          return RefreshIndicator(
            onRefresh: _engine.syncNow,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                FlowCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(syncSubtitle(s), style: t.titleLarge),
                    const SizedBox(height: 8),
                    Text(last == null ? 'Last synced: never' : 'Last synced: ${DateFormat('d MMM, HH:mm').format(last.toLocal())}', style: t.bodySmall),
                    Text(s.pending == 0 ? 'Nothing waiting to be sent' : '${s.pending} change${s.pending == 1 ? '' : 's'} waiting to be sent', style: t.bodySmall),
                    if (s.pendingUploads > 0)
                      Text('${s.pendingUploads} photo${s.pendingUploads == 1 ? '' : 's'} waiting to upload', key: const ValueKey('pending_uploads'), style: t.bodySmall),
                    if (s.state == SyncState.offline)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text('You can keep using the app. Changes are saved on this phone and sent when you are back online.', style: t.bodySmall),
                      ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: syncing ? null : _engine.syncNow,
                        icon: syncing
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.sync),
                        label: Text(syncing ? 'Syncing…' : 'Sync now'),
                      ),
                    ),
                  ]),
                ),
                const SizedBox(height: 20),
                Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 8), child: Text('Needs attention', style: t.titleSmall)),
                FlowCard(
                  child: _failed.isEmpty
                      ? Row(children: [
                          Icon(Icons.check_circle_outline, color: AppTheme.money(context, income: true)),
                          const SizedBox(width: 12),
                          Expanded(child: Text('All synced. Nothing needs your attention.', style: t.bodyMedium)),
                        ])
                      : Column(children: [
                          for (var i = 0; i < _failed.length; i++) ...[
                            if (i > 0) Divider(height: 1, color: AppTheme.rule(context)),
                            _tile(_failed[i], prefs),
                          ],
                        ]),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
