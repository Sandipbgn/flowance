import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/repositories/saving_goal_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/preferences_service.dart';
import '../../models/account_model.dart';
import '../../models/saving_goal_model.dart';
import '../../widgets/account_widgets.dart';
import '../../widgets/goal_widgets.dart';
import '../../widgets/reload_on_sync.dart';
import '../../widgets/sync_chip.dart';
import '../../widgets/ui.dart';

/// Wallet tab: the user's money objects, accounts and saving goals. Reads local data only.
class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key});

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> with ReloadOnSync {
  List<Account>? _accounts;
  List<SavingGoal> _goals = const [];

  @override
  void initState() {
    super.initState();
    reloadFromSync();
  }

  @override
  Future<void> reloadFromSync() async {
    // Each list loads on its own: a failing goals table must not hide the accounts.
    List<Account>? accounts;
    var goals = _goals;
    try {
      accounts = await context.read<AccountRepository>().getAccounts();
    } catch (_) {}
    if (!mounted) return;
    try {
      goals = await context.read<SavingGoalRepository>().getSavingGoals();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _accounts = accounts ?? _accounts ?? const [];
      _goals = goals;
    });
  }

  Future<void> _push(String route, {Object? arguments}) async {
    await Navigator.of(context).pushNamed(route, arguments: arguments);
    if (mounted) reloadFromSync();
  }

  Future<void> _editAccount(Account? a) async {
    await showAccountEditor(context, existing: _accounts ?? const [], edit: a);
    if (mounted) reloadFromSync();
  }

  void _transfer() {
    if (activeAccounts(_accounts ?? const []).length < 2) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Add a second account to move money between accounts.')));
      return;
    }
    _push(AppRoutes.addTransfer);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final theme = Theme.of(context);
    final all = _accounts;
    final active = activeAccounts(all ?? const []);
    final canTransfer = active.length >= 2;
    final goals = (_goals.where((g) => !g.isAchieved).toList()..sort((a, b) => a.targetDate.compareTo(b.targetDate)));

    return RefreshIndicator(
      onRefresh: () async {
        final e = engineOf(context);
        await reloadFromSync();
        e?.syncNow();
      },
      child: ListView(padding: EdgeInsets.zero, physics: const AlwaysScrollableScrollPhysics(), children: [
        GradientHeader(
          padding: EdgeInsets.fromLTRB(20, MediaQuery.of(context).padding.top + 14, 20, 22),
          child: Column(children: [
            const Row(children: [
              Expanded(child: Text('Wallet', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700))),
              SyncChip(onDark: true),
            ]),
            const SizedBox(height: 16),
            const Text('Net worth', style: TextStyle(color: Colors.white, fontSize: 14)),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(prefs.formatMoney(netWorth(active)), key: const ValueKey('wallet_net_worth'), style: AppTheme.amount(context, size: 42, color: Colors.white)),
            ),
            const SizedBox(height: 4),
            Text('${active.length} ${active.length == 1 ? 'account' : 'accounts'}', style: const TextStyle(color: Colors.white, fontSize: 13)),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(child: _HeaderAction(key: const ValueKey('wallet_add_account'), icon: Icons.add, label: 'Add account', onTap: all == null ? null : () => _editAccount(null))),
              const SizedBox(width: 12),
              Expanded(child: _HeaderAction(key: const ValueKey('wallet_transfer'), icon: Icons.swap_horiz, label: 'Transfer', dimmed: !canTransfer, onTap: all == null ? null : _transfer)),
            ]),
          ]),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 110 + MediaQuery.of(context).padding.bottom),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (all != null && !canTransfer && active.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12, left: 4),
                child: Text('Add a second account to move money between accounts.', style: theme.textTheme.bodySmall),
              ),
            _accountsCard(prefs, theme, active),
            const SizedBox(height: 16),
            _goalsCard(prefs, theme, goals),
          ]),
        ),
      ]),
    );
  }

  Widget _title(ThemeData theme, String title, String action, VoidCallback onTap, {Key? key}) => Row(children: [
        Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
        TextButton(key: key, onPressed: onTap, child: Text(action)),
      ]);

  Widget _empty(ThemeData theme, {required Key key, required IconData icon, required String title, required String body, required String cta, required VoidCallback onTap}) =>
      Column(key: key, children: [
        const SizedBox(height: 8),
        Icon(icon, size: 40, color: AppTheme.sub(context)),
        const SizedBox(height: 10),
        Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(body, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
        const SizedBox(height: 12),
        FilledButton(onPressed: onTap, child: Text(cta)),
        const SizedBox(height: 4),
      ]);

  Widget _accountsCard(PreferencesService prefs, ThemeData theme, List<Account> active) {
    final shown = active.take(5).toList();
    return FlowCard(
      key: const ValueKey('wallet_accounts'),
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: _title(theme, 'Accounts', 'Manage', () => _push(AppRoutes.accounts), key: const ValueKey('wallet_manage_accounts')),
        ),
        if (_accounts == null)
          const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
        else if (active.isEmpty)
          Padding(
            padding: const EdgeInsets.all(8),
            child: _empty(theme,
                key: const ValueKey('wallet_accounts_empty'),
                icon: Icons.account_balance_wallet_outlined,
                title: 'No accounts yet',
                body: 'Add cash, bank or wallet accounts to see where your money is.',
                cta: 'Add account',
                onTap: () => _editAccount(null)),
          )
        else ...[
          for (final a in shown)
            AccountTile(account: a, subtitle: accountVisual(a.type).label, balance: prefs.formatMoney(a.balance), onTap: () => _editAccount(a)),
          if (active.length > shown.length)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: TextButton(onPressed: () => _push(AppRoutes.accounts), child: Text('See ${active.length - shown.length} more')),
            ),
        ],
      ]),
    );
  }

  Widget _goalsCard(PreferencesService prefs, ThemeData theme, List<SavingGoal> goals) => FlowCard(
        key: const ValueKey('wallet_goals'),
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title(theme, 'Saving goals', 'See all', () => _push(AppRoutes.savings), key: const ValueKey('wallet_see_goals')),
          if (goals.isEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _empty(theme,
                  key: const ValueKey('wallet_goals_empty'),
                  icon: Icons.savings_outlined,
                  title: 'No saving goals yet',
                  body: 'Save towards something that matters and track your progress here.',
                  cta: 'Create a goal',
                  onTap: () => _push(AppRoutes.createSavingGoal)),
            )
          else
            for (final g in goals.take(3)) _goalRow(g, prefs, theme),
        ]),
      );

  Widget _goalRow(SavingGoal g, PreferencesService prefs, ThemeData theme) {
    final style = GoalStyle.parse(g.iconName);
    final pct = (progressOf(g) * 100).floor();
    return InkWell(
      key: ValueKey('wallet_goal_${g.id}'),
      borderRadius: BorderRadius.circular(14),
      onTap: () => _push('${AppRoutes.savings}/${g.id}'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 8, 8, 8),
        child: Row(children: [
          IconTile(icon: style.icon, color: style.tint, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                const SizedBox(width: 8),
                Text('$pct%', style: AppTheme.amount(context, size: 13)),
              ]),
              const SizedBox(height: 6),
              FlowBar(value: progressOf(g), color: style.tint),
              const SizedBox(height: 4),
              Text('${prefs.formatMoney(g.currentAmount)} of ${prefs.formatMoney(g.targetAmount)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Translucent pill button for the gradient header (48px high).
class _HeaderAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool dimmed;
  final VoidCallback? onTap;
  const _HeaderAction({super.key, required this.icon, required this.label, required this.onTap, this.dimmed = false});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: onTap != null && !dimmed,
        label: label,
        excludeSemantics: true,
        child: Opacity(
          opacity: dimmed ? 0.5 : 1,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(color: Colors.white.withOpacity(0.18), borderRadius: BorderRadius.circular(16)),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, color: Colors.white, size: 20),
                const SizedBox(width: 6),
                Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14))),
              ]),
            ),
          ),
        ),
      );
}
