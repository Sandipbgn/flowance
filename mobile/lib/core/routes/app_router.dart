import 'package:flutter/material.dart';

// Screens
import '../../screens/splash_screen.dart';
import '../../screens/home_screen.dart';
import '../../screens/auth/login_screen.dart';
import '../../screens/auth/register_screen.dart';
import '../../screens/budget/budget_overview_screen.dart';
import '../../screens/budget/create_budget_screen.dart';
import '../../screens/insights/insights_screen.dart';
import '../../screens/profile/my_profile_screen.dart';
import '../../screens/profile/signed_in_devices_screen.dart';
import '../../screens/savings/savings_goals_screen.dart';
import '../../screens/savings/create_saving_goal_screen.dart';
import '../../screens/savings/saving_goal_details_screen.dart';
import '../../screens/catalog/manage_catalog_screen.dart';
import '../../screens/notifications/notifications_screen.dart';
import '../../screens/profile/preferences_screen.dart';
import '../../screens/add/add_transaction_screen.dart';
import '../../screens/activity/activity_screen.dart';
import '../../screens/accounts/accounts_screen.dart';
import '../../screens/sync/sync_screen.dart';

class AppRouter {
  // Used by MaterialApp.onGenerateRoute: every Navigator.pushNamed in the app lands here.
  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    final name = settings.name ?? '';
    final args = settings.arguments;
    Route<dynamic> sheet(AddTransactionScreen w) => addSheetRoute<dynamic>(settings, w);
    Route<dynamic> page(Widget w) => MaterialPageRoute(builder: (_) => w, settings: settings);

    // Parameterised routes: /savings/<goalId> and /savings/<goalId>/edit
    final goal = RegExp(r'^/savings/([^/]+)(/edit)?$').firstMatch(name);
    if (goal != null && goal.group(1) != 'create') {
      final id = goal.group(1)!;
      return page(goal.group(2) != null
          ? CreateSavingGoalScreen(goalId: id)
          : SavingGoalDetailsScreen(goalId: id));
    }

    switch (name) {
      case AppRoutes.splash:
        return page(const SplashScreen());
      case AppRoutes.login:
        return page(const LoginScreen());
      case AppRoutes.register:
        return page(const RegisterScreen());
      case AppRoutes.home:
        return page(const HomeScreen());
      case AppRoutes.budget:
        return page(const BudgetOverviewScreen());
      case AppRoutes.createBudget:
        // arguments: optional Map with 'budgetId' (edit) — the screen also reads the map itself
        return page(CreateBudgetScreen(
            budgetId: args is Map ? args['budgetId'] as String? : null));
      case AppRoutes.expenses:
        return page(const ActivityScreen());
      case AppRoutes.addExpense:
        return sheet(const AddTransactionScreen());
      case AppRoutes.activity:
        // optional arguments: {category, type, from, to} open it pre-filtered
        return page(ActivityScreen.fromArgs(args));
      case AppRoutes.editExpense:
        // arguments: expense id (String) or {'expenseId': ...}
        final id = args is String ? args : (args is Map ? args['expenseId'] as String? : null);
        return sheet(id == null ? const AddTransactionScreen() : AddTransactionScreen(expenseId: id));
      case AppRoutes.insights:
        return page(const InsightsScreen());
      case AppRoutes.profile:
        return page(const MyProfileScreen()); // legacy /profile deep link: the old Settings tab is now the Profile 'App' section
      case AppRoutes.me:
        return page(const MyProfileScreen());
      case AppRoutes.devices:
        return page(const SignedInDevicesScreen());
      case AppRoutes.savings:
        return page(const SavingsGoalsScreen());
      case AppRoutes.createSavingGoal:
        return page(const CreateSavingGoalScreen());
      case AppRoutes.income:
        return page(const ActivityScreen());
      case AppRoutes.addIncome:
        // arguments: an income JSON map to edit; none = the new add form on its Income side
        return sheet(args is Map<String, dynamic>
            ? AddTransactionScreen(income: true, incomeData: args)
            : const AddTransactionScreen(income: true));
      case AppRoutes.accounts:
        return page(const AccountsScreen());
      case AppRoutes.addTransfer:
        return sheet(const AddTransactionScreen(startAsTransfer: true));
      case AppRoutes.editTransfer:
        // arguments: a transfer JSON map to edit
        return sheet(args is Map<String, dynamic> ? AddTransactionScreen(transferData: args) : const AddTransactionScreen());
      case AppRoutes.manageCatalog:
        return page(const ManageCatalogScreen());
      case AppRoutes.notifications:
        return page(const NotificationsScreen());
      case AppRoutes.preferences:
        return page(const PreferencesScreen());
      case AppRoutes.syncStatus:
        return page(const SyncScreen());
      default:
        return page(Scaffold(
          appBar: AppBar(title: const Text('Page not found')),
          body: Center(child: Text('No page for "$name"')),
        ));
    }
  }
}

class AppRoutes {
  // Main routes
  static const String splash = '/splash';
  static const String login = '/login';
  static const String register = '/register';
  static const String home = '/home';

  // Feature routes
  static const String budget = '/budget';
  static const String createBudget = '/budget/create';
  static const String expenses = '/expenses';
  static const String addExpense = '/expenses/add';
  static const String editExpense = '/expenses/edit'; // Added missing route
  static const String activity = '/activity';
  static const String insights = '/insights';
  static const String profile = '/profile';
  static const String me = '/me';
  static const String devices = '/me/devices';

  // Server-backed features
  static const String income = '/income';
  static const String addIncome = '/income/add';
  static const String accounts = '/accounts';
  static const String addTransfer = '/transfers/add';
  static const String editTransfer = '/transfers/edit';
  static const String manageCatalog = '/catalog';
  static const String notifications = '/notifications';
  static const String preferences = '/profile/preferences';
  static const String syncStatus = '/sync';

  // Savings routes
  static const String savings = '/savings';
  static const String createSavingGoal = '/savings/create';
  static const String savingGoalDetails = '/savings/:goalId';
}
