import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:provider/provider.dart';
import '../core/constants/app_theme.dart';
import '../core/routes/app_router.dart';
import '../core/services/auth_service.dart';
import '../core/services/preferences_service.dart';
import '../core/services/reminder_service.dart';
import '../core/services/sync_service.dart';
import '../core/voice/voice_queue.dart';
import '../core/voice/voice_service.dart';
import 'voice/voice_entry.dart';
import 'budget/budget_overview_screen.dart';
import 'dashboard/dashboard_screen.dart';
import 'insights/insights_screen.dart';
import 'wallet/wallet_screen.dart';

/// App shell: Home | Insight | (+) | Budget | Wallet.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  // Bumped after something is added so tabs that do not watch local data themselves reload.
  // Home and Insight refresh on their own (local writes + sync), so they keep their state (month, period).
  int _version = 0;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final auth = context.read<AuthService>();
    await auth.checkAuthStatus();
    if (!mounted) return;
    final prefs = context.read<PreferencesService>();
    final reminders = context.read<ReminderService>();
    await prefs.load();
    if (!mounted) return;
    // Re-schedules the 8 pm reminder on each launch (no permission prompt here).
    reminders.apply(prefs.summaryReminders);
    context.read<SyncService>().sync();
    context.read<VoiceQueue?>()?.activate(); // send waiting voice notes, save the ones whose review time is over
  }

  // Switching tabs never waits for the network: every tab reads the local database.
  void _go(int i) => setState(() => _tab = i);

  Future<void> _add() async {
    await Navigator.of(context).pushNamed(AppRoutes.addExpense);
    if (!mounted) return;
    setState(() => _version++);
  }

  /// Long-press on +: record a voice note straight away (the mic in the add sheet does the same).
  Future<void> _addByVoice() async {
    final voice = context.read<VoiceService?>();
    if (voice == null || !voice.available) return;
    final saved = await startVoiceEntry(context);
    if (saved > 0 && mounted) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final voice = context.watch<VoiceService?>();
    final pages = <Widget>[
      DashboardScreen(key: const ValueKey('home'), onSeeAll: () => _go(1)),
      const InsightsScreen(key: ValueKey('insight')),
      BudgetOverviewScreen(key: ValueKey('budget$_version')),
      WalletScreen(key: ValueKey('wallet$_version')),
    ];
    // Home and Wallet draw their own top area; the other two get a plain title bar.
    final PreferredSizeWidget? bar = _tab == 1 || _tab == 2
        ? AppBar(
            title: Text(_tab == 1 ? 'Insight' : 'Budget'),
            actions: [
              IconButton(
                tooltip: 'Notifications',
                icon: const Icon(Icons.notifications_none),
                onPressed: () => Navigator.of(context).pushNamed(AppRoutes.notifications),
              ),
            ],
          )
        : null;

    // Back on another tab goes to Home first; back on Home leaves the app.
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _tab = 0);
      },
      child: Scaffold(
      extendBody: true,
      appBar: bar,
      body: IndexedStack(index: _tab, children: pages),
      floatingActionButton: AddFab(onAdd: _add, onVoice: voice?.available ?? false ? _addByVoice : null),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      bottomNavigationBar: BottomAppBar(
        notchMargin: 7,
        child: Row(children: [
          _NavItem(Icons.home_outlined, Icons.home_rounded, 'Home', _tab == 0, () => _go(0)),
          _NavItem(Icons.show_chart, Icons.show_chart, 'Insight', _tab == 1, () => _go(1)),
          const SizedBox(width: 76), // room for the docked +
          _NavItem(Icons.pie_chart_outline, Icons.pie_chart, 'Budget', _tab == 2, () => _go(2)),
          _NavItem(Icons.account_balance_wallet_outlined, Icons.account_balance_wallet, 'Wallet', _tab == 3, () => _go(3)),
        ]),
      ),
    ));
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon, activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _NavItem(this.icon, this.activeIcon, this.label, this.selected, this.onTap);

  @override
  Widget build(BuildContext context) {
    final color = selected ? (AppTheme.isDark(context) ? AppTheme.indigoLight : AppTheme.indigo) : AppTheme.sub(context);
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(selected ? activeIcon : icon, color: color, size: 25),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: color)),
          ]),
        ),
      ),
    );
  }
}

/// The docked +. Tap adds a transaction; long-press (and the screen-reader action "Add by voice") starts a voice note when
/// [onVoice] is set. The FAB's own tooltip is long-press too, so the label is a Semantics label instead.
class AddFab extends StatelessWidget {
  final VoidCallback onAdd;
  final VoidCallback? onVoice;
  const AddFab({super.key, required this.onAdd, this.onVoice});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Add transaction',
        customSemanticsActions: {if (onVoice != null) const CustomSemanticsAction(label: 'Add by voice'): onVoice!},
        child: GestureDetector(
          key: const ValueKey('fab_long_press'),
          onLongPress: onVoice,
          child: SizedBox(
            width: 62,
            height: 62,
            child: FloatingActionButton(onPressed: onAdd, child: const Icon(Icons.add, size: 32)),
          ),
        ),
      );
}
