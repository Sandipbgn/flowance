import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/constants/app_theme.dart';
import '../core/services/auth_service.dart';
import '../core/routes/app_router.dart';
import '../core/services/sync_service.dart';
import '../core/services/preferences_service.dart';
import 'dashboard/dashboard_screen.dart';
import 'income/income_list_screen.dart';
import 'budget/budget_overview_screen.dart';
import 'expenses/expense_list_screen.dart';
import 'insights/insights_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  _HomeScreenState createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentIndex = 0;

  // Dashboard / Insights / Income read server data, so sync before showing them.
  static const _serverTabs = {0, 2, 4};

  final List<Widget> _screens = [
    const DashboardScreen(),
    const ExpenseListScreen(),
    const IncomeListScreen(),
    const BudgetOverviewScreen(),
    const InsightsScreen(),
  ];

  final List<String> _titles = [
    'Dashboard',
    'Expenses',
    'Income',
    'Budget',
    'Insights & Reports',
  ];

  @override
  void initState() {
    super.initState();
    _checkAuthStatus();
  }

  Future<void> _checkAuthStatus() async {
    final authService = Provider.of<AuthService>(context, listen: false);
    await authService.checkAuthStatus();
    if (!mounted) return;
    Provider.of<PreferencesService>(context, listen: false).load();
    Provider.of<SyncService>(context, listen: false).sync();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _titles[_currentIndex],
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Notifications',
            icon: const Icon(Icons.notifications_outlined),
            onPressed: () =>
                Navigator.of(context).pushNamed(AppRoutes.notifications),
          ),
          IconButton(
            tooltip: 'Savings goals',
            icon: const Icon(Icons.savings_outlined),
            onPressed: () => Navigator.of(context).pushNamed(AppRoutes.savings),
          ),
          IconButton(
            tooltip: 'Profile',
            icon: const Icon(Icons.person_outline),
            onPressed: () => Navigator.of(context).pushNamed(AppRoutes.profile),
          ),
        ],
      ),
      body: IndexedStack(index: _currentIndex, children: _screens),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (index) async {
          if (_serverTabs.contains(index)) {
            // Push local changes first so server-computed numbers are current.
            await Provider.of<SyncService>(context, listen: false).sync();
            if (!mounted) return;
          }
          setState(() {
            _currentIndex = index;
          });
        },
        type: BottomNavigationBarType.fixed,
        selectedItemColor: AppTheme.primaryColor,
        unselectedItemColor: Colors.grey,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.dashboard), label: 'Home'),
          BottomNavigationBarItem(
            icon: Icon(Icons.receipt_long),
            label: 'Expenses',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.trending_up),
            label: 'Income',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.account_balance_wallet),
            label: 'Budget',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.insights),
            label: 'Insights',
          ),
        ],
      ),
    );
  }
}
