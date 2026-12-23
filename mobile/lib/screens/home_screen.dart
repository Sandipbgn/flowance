import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/constants/app_theme.dart';
import '../core/routes/app_router.dart';
import '../core/services/auth_service.dart';
import '../core/services/preferences_service.dart';
import '../core/services/reminder_service.dart';
import '../core/services/sync_service.dart';
import 'budget/budget_overview_screen.dart';
import 'dashboard/dashboard_screen.dart';
import 'insights/insights_screen.dart';
import 'profile/profile_screen.dart';

/// App shell: Home | Insight | (+) | Budget | Settings.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  // Bumped after something is added so every tab reloads its data.
  int _version = 0;

  // Home and Insight read server-computed numbers: push local changes first.
  static const _serverTabs = {0, 1};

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
  }

  Future<void> _go(int i) async {
    if (_serverTabs.contains(i)) {
      await context.read<SyncService>().sync();
      if (!mounted) return;
    }
    setState(() => _tab = i);
  }

  Future<void> _add() async {
    await Navigator.of(context).pushNamed(AppRoutes.addExpense);
    if (!mounted) return;
    await context.read<SyncService>().sync();
    if (!mounted) return;
    setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      DashboardScreen(key: ValueKey('home$_version'), onSeeAll: () => _go(1)),
      InsightsScreen(key: ValueKey('insight$_version')),
      BudgetOverviewScreen(key: ValueKey('budget$_version')),
      ProfileScreen(key: ValueKey('settings$_version')),
    ];
    // Home and Settings draw their own top area; the other two get a plain title bar.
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
      floatingActionButton: SizedBox(
        width: 62,
        height: 62,
        child: FloatingActionButton(
          tooltip: 'Add transaction',
          onPressed: _add,
          child: const Icon(Icons.add, size: 32),
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      bottomNavigationBar: BottomAppBar(
        notchMargin: 7,
        child: Row(children: [
          _NavItem(Icons.home_outlined, Icons.home_rounded, 'Home', _tab == 0, () => _go(0)),
          _NavItem(Icons.show_chart, Icons.show_chart, 'Insight', _tab == 1, () => _go(1)),
          const SizedBox(width: 76), // room for the docked +
          _NavItem(Icons.account_balance_wallet_outlined, Icons.account_balance_wallet, 'Budget', _tab == 2, () => _go(2)),
          _NavItem(Icons.tune, Icons.tune, 'Settings', _tab == 3, () => _go(3)),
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
