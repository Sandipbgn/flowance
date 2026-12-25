import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/local/db_provider.dart';
import '../../core/local/tx_history.dart';
import '../../core/services/preferences_service.dart';

// ---- pure helpers (unit tested) ----

String sourceLabel(String source) => switch (source) {
      'voice' => 'Voice note',
      'voice-auto' => 'Voice note, saved automatically',
      'currency' => 'Currency change',
      _ => 'You',
    };

String actionLabel(HistoryEntry e) {
  final noun = e.entity == 'income' ? 'income' : 'expense';
  return switch (e.action) {
    'create' => 'Added $noun',
    'delete' => 'Deleted $noun',
    'revert' => 'Undid a change to $noun',
    _ => 'Changed $noun',
  };
}

/// "Lunch · Rs 250", or "Amount Rs 250 → Rs 300" style detail for an edit.
String entryTitle(HistoryEntry e, String Function(num) money) {
  final r = e.shown;
  if (r == null) return actionLabel(e);
  final amount = r['amount'] is num ? money(r['amount'] as num) : '';
  return '${r['description'] ?? ''}${amount.isEmpty ? '' : ' · $amount'}';
}

String? changeDetail(HistoryEntry e, String Function(num) money) {
  final b = e.before, a = e.after;
  if (b == null || a == null) return null;
  final parts = <String>[];
  if (b['amount'] != a['amount'] && b['amount'] is num && a['amount'] is num) {
    parts.add('Amount ${money(b['amount'] as num)} → ${money(a['amount'] as num)}');
  }
  for (final k in const ['description', 'category', 'date', 'note', 'accountId']) {
    if (b[k] != a[k]) parts.add(const {'description': 'Name', 'category': 'Category', 'date': 'Date', 'note': 'Note', 'accountId': 'Account'}[k]!);
  }
  return parts.isEmpty ? null : parts.join(', ');
}

class _Group {
  final String? batchId;
  final List<HistoryEntry> entries;
  _Group(this.batchId, this.entries);
}

List<_Group> _group(List<HistoryEntry> all) {
  final out = <_Group>[];
  for (final e in all) {
    if (e.batchId != null && out.isNotEmpty && out.last.batchId == e.batchId) {
      out.last.entries.add(e);
    } else {
      out.add(_Group(e.batchId, [e]));
    }
  }
  return out;
}

/// Profile > Data > Activity log, or one transaction's history when [txId] is given.
class ActivityLogScreen extends StatefulWidget {
  final String? txId;
  const ActivityLogScreen({super.key, this.txId});
  @override
  State<ActivityLogScreen> createState() => _ActivityLogScreenState();
}

class _ActivityLogScreenState extends State<ActivityLogScreen> {
  List<HistoryEntry>? _entries;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await DBProvider().database;
    final list = await TxHistory.list(db, txId: widget.txId);
    if (mounted) setState(() => _entries = list);
  }

  String Function(num) get _money => context.read<PreferencesService?>()?.formatMoney ?? (n) => n.toStringAsFixed(2);

  Future<void> _revert({int? entryId, String? batchId, String? extraNote}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final db = await DBProvider().database;
      var res = await TxHistory.revert(db, entryId: entryId, batchId: batchId);
      if (res.needsConfirm) {
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Changed again since'),
            content: Text('This transaction was changed again after this entry. Reverting will also undo those later changes.'
                '${extraNote == null ? '' : '\n\n$extraNote'}'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Revert anyway')),
            ],
          ),
        );
        if (ok != true) return;
        res = await TxHistory.revert(db, entryId: entryId, batchId: batchId, confirmed: true);
      }
      if (mounted && res.reverted > 0) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.reverted == 1 ? 'Reverted.' : 'Reverted ${res.reverted} entries.')));
      }
      await _load();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not revert. Nothing was changed.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _tile(HistoryEntry e) {
    final t = Theme.of(context).textTheme;
    final detail = changeDetail(e, _money);
    final when = DateFormat('d MMM, HH:mm').format(e.at.toLocal());
    final src = sourceLabel(e.source);
    return Padding(
      key: ValueKey('entry_${e.id}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(actionLabel(e), style: t.bodySmall),
            Text(entryTitle(e, _money), style: t.titleMedium),
            if (detail != null) Text(detail, style: t.bodySmall),
            Text(src == 'You' ? when : '$when · $src', style: t.bodySmall),
          ]),
        ),
        if (e.revertedBy != null)
          Text('Reverted', style: t.bodySmall)
        else if (e.canRevert)
          TextButton(onPressed: _busy ? null : () => _revert(entryId: e.id), child: const Text('Revert')),
      ]),
    );
  }

  Widget _groupView(_Group g) {
    if (g.entries.length == 1) return _tile(g.entries.first);
    final t = Theme.of(context).textTheme;
    final first = g.entries.first;
    final open = g.entries.any((e) => e.canRevert);
    final currency = first.source == 'currency';
    final label = first.action == 'revert' ? 'Undo' : sourceLabel(first.source);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(border: Border.all(color: AppTheme.rule(context)), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('$label · ${g.entries.length} entries', style: t.titleSmall)),
          if (open)
            TextButton(
              key: ValueKey('batch_${g.batchId}'),
              onPressed: _busy
                  ? null
                  : () => _revert(
                      batchId: g.batchId, extraNote: currency ? 'This only restores your transactions, not accounts, budgets or goals.' : null),
              child: const Text('Revert all'),
            ),
        ]),
        for (final e in g.entries) _tile(e),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _entries;
    return Scaffold(
      appBar: AppBar(title: Text(widget.txId == null ? 'Activity log' : 'History')),
      body: list == null
          ? const Center(child: CircularProgressIndicator())
          : list.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('No changes yet. When you add, edit or delete a transaction, it appears here and you can undo it.', textAlign: TextAlign.center),
                  ),
                )
              : ListView(padding: const EdgeInsets.all(16), children: [
                  for (final g in _group(list)) _groupView(g),
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text('Kept on this phone for $kHistoryDays days. It is not shared with your other devices.', style: Theme.of(context).textTheme.bodySmall),
                  ),
                ]),
    );
  }
}
