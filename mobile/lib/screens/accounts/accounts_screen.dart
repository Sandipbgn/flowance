import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/services/preferences_service.dart';
import '../../models/account_model.dart';
import '../../widgets/account_widgets.dart';
import '../../widgets/sync_chip.dart';
import '../../widgets/ui.dart';

/// Accounts with locally computed balances and total net worth. Works fully offline.
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> with LocalDataRefresh {
  List<Account>? _all;
  bool _showArchived = false;

  @override
  void initState() {
    super.initState();
    reloadLocal();
  }

  @override
  Future<void> reloadLocal() async {
    final list = await context.read<AccountRepository>().getAccounts();
    if (mounted) setState(() => _all = list);
  }

  Future<void> _add() => _editor(null);

  Future<void> _editor(Account? a) async {
    await showAccountEditor(context, existing: _all ?? const [], edit: a);
    if (mounted) reloadLocal();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final theme = Theme.of(context);
    final all = _all ?? const <Account>[];
    final active = activeAccounts(all);
    final archived = [for (final a in all) if (a.archived) a];
    final total = netWorth(all);

    Widget body;
    if (_all == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (all.isEmpty) {
      body = ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        const SizedBox(height: 90),
        Icon(Icons.account_balance_wallet_outlined, size: 52, color: AppTheme.sub(context)),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text('No accounts yet', textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            'Add cash, bank or wallet accounts to see where your money is and move it between them.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 16),
        Center(child: FilledButton(onPressed: _add, child: const Text('Add account'))),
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
        actions: [IconButton(tooltip: 'Add account', icon: const Icon(Icons.add), onPressed: _all == null ? null : _add)],
      ),
      body: RefreshIndicator(onRefresh: () async {
        final e = engineOf(context);
        await reloadLocal();
        e?.syncNow();
      }, child: body),
    );
  }

  Widget _tile(Account a, PreferencesService prefs) => AccountTile(
        account: a,
        subtitle: a.archived ? '${accountVisual(a.type).label} • archived' : accountVisual(a.type).label,
        balance: prefs.formatMoney(a.balance),
        onTap: () => _editor(a),
      );
}
