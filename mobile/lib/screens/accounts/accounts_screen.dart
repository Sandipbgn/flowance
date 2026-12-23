import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/services/account_cache.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../models/account_model.dart';
import '../../widgets/account_widgets.dart';
import '../../widgets/ui.dart';

/// Accounts with server-computed balances and total net worth. Falls back to the cached copy offline.
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  AccountsResult? _res;
  bool _showArchived = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await loadAccounts(context.read<FinanceApi>());
    if (mounted) setState(() => _res = r);
  }

  Future<void> _add() => _editor(null);

  Future<void> _editor(Account? a) async {
    if (_res?.offline ?? false) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text(kOfflineAccountMsg)));
      return;
    }
    final saved = await showAccountEditor(context, existing: _res?.accounts ?? const [], edit: a);
    if (saved != null) _load();
  }

  String _asOf(DateTime d, PreferencesService prefs) {
    final h = d.hour.toString().padLeft(2, '0'), m = d.minute.toString().padLeft(2, '0');
    return 'Offline. Balances as of ${prefs.formatDate(d)}, $h:$m.';
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final theme = Theme.of(context);
    final res = _res;
    final all = res?.accounts ?? const <Account>[];
    final active = activeAccounts(all);
    final archived = [for (final a in all) if (a.archived) a];
    final total = netWorth(all);

    Widget body;
    if (res == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (all.isEmpty) {
      body = ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        const SizedBox(height: 90),
        Icon(res.offline ? Icons.cloud_off : Icons.account_balance_wallet_outlined, size: 52, color: AppTheme.sub(context)),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(res.offline ? 'Could not load your accounts' : 'No accounts yet', textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            res.offline ? 'Check your connection and pull down to try again.' : 'Add cash, bank or wallet accounts to see where your money is and move it between them.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 16),
        if (!res.offline) Center(child: FilledButton(onPressed: _add, child: const Text('Add account'))),
      ]);
    } else {
      body = ListView(physics: const AlwaysScrollableScrollPhysics(), padding: EdgeInsets.zero, children: [
        GradientHeader(
          child: Column(children: [
            const Text('Net worth', style: TextStyle(color: Colors.white, fontSize: 14)),
            const SizedBox(height: 2),
            FittedBox(fit: BoxFit.scaleDown, child: Text(prefs.formatMoney(total), style: AppTheme.amount(context, size: 40, color: Colors.white))),
            const SizedBox(height: 4),
            Text('${active.length} ${active.length == 1 ? 'account' : 'accounts'}', style: const TextStyle(color: Colors.white, fontSize: 13)),
          ]),
        ),
        if (res.offline)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(children: [
              Icon(Icons.cloud_off, size: 16, color: AppTheme.sub(context)),
              const SizedBox(width: 6),
              Expanded(child: Text(_asOf(res.asOf!, prefs), style: theme.textTheme.bodySmall)),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (active.isEmpty)
              FlowCard(child: Text('All your accounts are archived. Add a new one to start tracking again.', style: theme.textTheme.bodySmall))
            else
              FlowCard(padding: EdgeInsets.zero, child: Column(children: [for (final a in active) _tile(a, prefs)])),
            if (archived.isNotEmpty) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => setState(() => _showArchived = !_showArchived),
                icon: Icon(_showArchived ? Icons.expand_less : Icons.expand_more),
                label: Text('Archived (${archived.length})'),
              ),
              if (_showArchived) FlowCard(padding: EdgeInsets.zero, child: Column(children: [for (final a in archived) _tile(a, prefs)])),
            ],
          ]),
        ),
      ]);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Accounts'),
        actions: [IconButton(tooltip: 'Add account', icon: const Icon(Icons.add), onPressed: res == null ? null : _add)],
      ),
      body: RefreshIndicator(onRefresh: _load, child: body),
    );
  }

  Widget _tile(Account a, PreferencesService prefs) => AccountTile(
        account: a,
        subtitle: a.archived ? '${accountVisual(a.type).label} • archived' : accountVisual(a.type).label,
        balance: prefs.formatMoney(a.balance),
        onTap: () => _editor(a),
      );
}
