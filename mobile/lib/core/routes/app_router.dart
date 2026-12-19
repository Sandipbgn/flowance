import 'package:flutter/material.dart';

// Screens
import '../../screens/splash_screen.dart';
import '../../screens/home_screen.dart';
import '../../screens/auth/login_screen.dart';
import '../../screens/auth/register_screen.dart';
import '../../screens/budget/budget_overview_screen.dart';
import '../../screens/budget/create_budget_screen.dart';
import '../../screens/expenses/expense_list_screen.dart';
import '../../screens/expenses/add_expense_screen.dart';
import '../../screens/insights/insights_screen.dart';
import '../../screens/profile/profile_screen.dart';
import '../../screens/savings/savings_goals_screen.dart';
import '../../screens/savings/create_saving_goal_screen.dart';
import '../../screens/savings/saving_goal_details_screen.dart';
import '../../screens/income/income_list_screen.dart';
import '../../screens/income/add_income_screen.dart';
import '../../screens/catalog/manage_catalog_screen.dart';
import '../../screens/notifications/notifications_screen.dart';
import '../../screens/profile/preferences_screen.dart';
import '../../screens/add/add_transaction_screen.dart';
import '../../screens/activity/activity_screen.dart';

class AppRouter {
  // Used by MaterialApp.onGenerateRoute: every Navigator.pushNamed in the app lands here.
  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    final name = settings.name ?? '';
    final args = settings.arguments;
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
        return page(const ExpenseListScreen());
      case AppRoutes.addExpense:
        return page(const AddTransactionScreen());
      case AppRoutes.activity:
        return page(const ActivityScreen());
      case AppRoutes.editExpense:
        // arguments: expense id (String) or {'expenseId': ...}
        return page(AddExpenseScreen(
            expenseId: args is String
                ? args
                : (args is Map ? args['expenseId'] as String? : null)));
      case AppRoutes.insights:
        return page(const InsightsScreen());
      case AppRoutes.profile:
        return page(const ProfileScreen());
      case AppRoutes.savings:
        return page(const SavingsGoalsScreen());
      case AppRoutes.createSavingGoal:
        return page(const CreateSavingGoalScreen());
      case AppRoutes.income:
        return page(const IncomeListScreen());
      case AppRoutes.addIncome:
        // arguments: an income JSON map to edit; none = the new add form on its Income side
        return page(args is Map<String, dynamic>
            ? AddIncomeScreen(income: args)
            : const AddTransactionScreen(income: true));
      case AppRoutes.manageCatalog:
        return page(const ManageCatalogScreen());
      case AppRoutes.notifications:
        return page(const NotificationsScreen());
      case AppRoutes.preferences:
        return page(const PreferencesScreen());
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

  // Server-backed features
  static const String income = '/income';
  static const String addIncome = '/income/add';
  static const String manageCatalog = '/catalog';
  static const String notifications = '/notifications';
  static const String preferences = '/profile/preferences';

  // Savings routes
  static const String savings = '/savings';
  static const String createSavingGoal = '/savings/create';
  static const String savingGoalDetails = '/savings/:goalId';
}
