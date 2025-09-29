import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'app.dart';
import 'core/services/auth_service.dart';
import 'core/services/expense_service.dart';
import 'core/services/budget_service.dart';
import 'core/services/analytics_service.dart';
import 'core/services/saving_goal_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Setup logging
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((record) {
    debugPrint(
        '${record.level.name}: ${record.time}: ${record.loggerName}: ${record.message}');
  });

  // Initialize services
  final authService = AuthService();
  final expenseService = ExpenseService();
  final budgetService = BudgetService();
  final analyticsService = AnalyticsService();
  final savingGoalService = SavingGoalService();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => authService),
        Provider(create: (_) => expenseService),
        Provider(create: (_) => budgetService),
        Provider(create: (_) => analyticsService),
        Provider(create: (_) => savingGoalService),
      ],
      child: const FlowanceApp(),
    ),
  );
}
