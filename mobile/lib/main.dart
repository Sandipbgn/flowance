import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'app.dart';
import 'core/services/auth_service.dart';
import 'core/services/expense_service.dart';
import 'core/repositories/unified_expense_repository.dart';
import 'core/repositories/expense_repository.dart';
import 'core/local/db_provider.dart';
import 'core/services/budget_service.dart';
import 'core/repositories/budget_repository.dart';
import 'core/local/local_budget_repository.dart';
import 'core/repositories/saving_goal_repository.dart';
import 'core/local/local_saving_goal_repository.dart';
import 'core/services/analytics_service.dart';
import 'core/services/saving_goal_service.dart';
import 'core/services/sync_service.dart';
import 'core/services/api_client.dart';
import 'core/services/finance_api.dart';
import 'core/services/preferences_service.dart';
import 'core/services/app_lock_service.dart';
import 'core/services/reminder_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  // Setup logging
  // Release builds log warnings and errors only (never request/response bodies or tokens).
  Logger.root.level = kReleaseMode ? Level.WARNING : Level.INFO;
  Logger.root.onRecord.listen((record) {
    debugPrint(
        '${record.level.name}: ${record.time}: ${record.loggerName}: ${record.message}');
  });

  // Initialize services
  final authService = AuthService();
  await authService.ready;
  final expenseService = ExpenseService();
  final expenseRepository = UnifiedExpenseRepository();
  final apiClient = ApiClient(authService);
  final financeApi = FinanceApi(apiClient);
  final preferencesService = PreferencesService(financeApi);
  final appLock = AppLockService();
  await appLock.load(); // before runApp so a locked app never flashes its content
  final reminders = ReminderService();
  final syncService = SyncService(api: apiClient, auth: authService);
  // Ensure local DB is initialized
  await DBProvider().database;
  final budgetService = BudgetService();
  final budgetRepository = LocalBudgetRepository();
  final analyticsService = AnalyticsService();
  final savingGoalService = SavingGoalService();
  final savingGoalRepository = LocalSavingGoalRepository();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => authService),
        Provider(create: (_) => expenseService),
        Provider<ExpenseRepository>(create: (_) => expenseRepository),
        Provider(create: (_) => apiClient),
        Provider(create: (_) => financeApi),
        ChangeNotifierProvider(create: (_) => preferencesService),
        ChangeNotifierProvider(create: (_) => appLock),
        Provider(create: (_) => reminders),
        Provider(create: (_) => syncService),
        Provider(create: (_) => budgetService),
        Provider<BudgetRepository>(create: (_) => budgetRepository),
        Provider(create: (_) => analyticsService),
        Provider(create: (_) => savingGoalService),
        Provider<SavingGoalRepository>(create: (_) => savingGoalRepository),
      ],
      child: const FlowanceApp(),
    ),
  );
}
