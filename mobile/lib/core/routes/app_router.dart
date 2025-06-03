import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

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
import '../../screens/debug/api_test_screen.dart';

class AppRouter {
  static final GoRouter router = GoRouter(
    initialLocation: '/splash',
    routes: [
      GoRoute(
        path: '/splash',
        name: 'splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: '/login',
        name: 'login',
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: '/register',
        name: 'register',
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: '/home',
        name: 'home',
        builder: (context, state) => const HomeScreen(),
      ),
      // Debug routes
      GoRoute(
        path: '/debug/api-test',
        name: 'apiTest',
        builder: (context, state) => const ApiTestScreen(),
      ),
      GoRoute(
        path: '/budget',
        name: 'budget',
        builder: (context, state) => const BudgetOverviewScreen(),
        routes: [
          GoRoute(
            path: 'create',
            name: 'createBudget',
            builder: (context, state) {
              final Map<String, dynamic>? extra =
                  state.extra as Map<String, dynamic>?;
              final String? budgetId = extra?['budgetId'];
              return CreateBudgetScreen(budgetId: budgetId);
            },
          ),
        ],
      ),
      GoRoute(
        path: '/expenses',
        name: 'expenses',
        builder: (context, state) => const ExpenseListScreen(),
        routes: [
          GoRoute(
            path: 'add',
            name: 'addExpense',
            builder: (context, state) {
              final Map<String, dynamic>? extra =
                  state.extra as Map<String, dynamic>?;
              final String? expenseId = extra?['expenseId'];
              return AddExpenseScreen(expenseId: expenseId);
            },
          ),
        ],
      ),
      GoRoute(
        path: '/insights',
        name: 'insights',
        builder: (context, state) => const InsightsScreen(),
      ),
      GoRoute(
        path: '/profile',
        name: 'profile',
        builder: (context, state) => const ProfileScreen(),
      ),
      GoRoute(
        path: '/savings',
        name: 'savings',
        builder: (context, state) => const SavingsGoalsScreen(),
        routes: [
          GoRoute(
            path: 'create',
            name: 'createSavingGoal',
            builder: (context, state) => const CreateSavingGoalScreen(),
          ),
          GoRoute(
            path: ':goalId',
            name: 'savingGoalDetails',
            builder: (context, state) {
              final goalId = state.pathParameters['goalId'] ?? '';
              return SavingGoalDetailsScreen(goalId: goalId);
            },
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) =>
        const Scaffold(body: Center(child: Text('Page not found!'))),
  );

  // Add onGenerateRoute method for MaterialApp router
  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    // Extract route name and arguments
    final name = settings.name;
    final arguments = settings.arguments;

    // Define routes
    switch (name) {
      case AppRoutes.splash:
        return MaterialPageRoute(builder: (_) => const SplashScreen());
      case AppRoutes.login:
        return MaterialPageRoute(builder: (_) => const LoginScreen());
      case AppRoutes.register:
        return MaterialPageRoute(builder: (_) => const RegisterScreen());
      case AppRoutes.home:
        return MaterialPageRoute(builder: (_) => const HomeScreen());
      case AppRoutes.budget:
        return MaterialPageRoute(builder: (_) => const BudgetOverviewScreen());
      case AppRoutes.createBudget:
        return MaterialPageRoute(builder: (_) => const CreateBudgetScreen());
      case AppRoutes.expenses:
        return MaterialPageRoute(builder: (_) => const ExpenseListScreen());
      case AppRoutes.addExpense:
        return MaterialPageRoute(builder: (_) => const AddExpenseScreen());
      case AppRoutes.insights:
        return MaterialPageRoute(builder: (_) => const InsightsScreen());
      case AppRoutes.profile:
        return MaterialPageRoute(builder: (_) => const ProfileScreen());
      case AppRoutes.savings:
        return MaterialPageRoute(builder: (_) => const SavingsGoalsScreen());
      case AppRoutes.createSavingGoal:
        return MaterialPageRoute(
            builder: (_) => const CreateSavingGoalScreen());
      case AppRoutes.apiTest:
        return MaterialPageRoute(builder: (_) => const ApiTestScreen());
      default:
        return MaterialPageRoute(
          builder: (_) => const Scaffold(
            body: Center(child: Text('Route not found')),
          ),
        );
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
  static const String insights = '/insights';
  static const String profile = '/profile';

  // Savings routes
  static const String savings = '/savings';
  static const String createSavingGoal = '/savings/create';
  static const String savingGoalDetails = '/savings/:goalId';

  // Debug routes
  static const String apiTest = '/debug/api-test';
}
