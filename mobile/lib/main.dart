import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'core/local/local_attachment_repository.dart';
import 'app.dart';
import 'core/services/auth_service.dart';
import 'core/repositories/unified_expense_repository.dart';
import 'core/repositories/expense_repository.dart';
import 'core/local/db_provider.dart';
import 'core/repositories/budget_repository.dart';
import 'core/local/local_budget_repository.dart';
import 'core/repositories/saving_goal_repository.dart';
import 'core/local/local_saving_goal_repository.dart';
import 'core/services/analytics_service.dart';
import 'core/services/sync_service.dart';
import 'core/local/local_income_repository.dart';
import 'core/local/local_transfer_repository.dart';
import 'core/local/local_account_repository.dart';
import 'core/local/local_catalog_repository.dart';
import 'core/repositories/income_repository.dart';
import 'core/repositories/transfer_repository.dart';
import 'core/repositories/account_repository.dart';
import 'core/repositories/catalog_repository.dart';
import 'core/services/api_client.dart';
import 'core/services/finance_api.dart';
import 'core/services/preferences_service.dart';
import 'core/services/app_lock_service.dart';
import 'core/services/reminder_service.dart';
import 'core/services/export_service.dart' show deleteExportFiles;
import 'core/services/secure_http.dart';
import 'core/voice/voice_autosave.dart';
import 'core/voice/voice_context.dart';
import 'core/voice/voice_note.dart';
import 'core/voice/voice_notify.dart';
import 'core/voice/voice_queue.dart';
import 'core/sync/connectivity.dart';
import 'core/voice/voice_files.dart' show DiskVoiceStore;
import 'core/voice/voice_recorder.dart' show SystemMicPermission;
import 'core/voice/voice_service.dart';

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

  // Leftover CSV exports (app killed while the share sheet was open) must not stay on the phone.
  try {
    await deleteExportFiles();
  } catch (_) {}
  // A recording left behind by a crash or a kill is removed by the voice queue when it starts (it keeps the queued ones).

  // Initialize services. SecureHttp throws here (release only) if the API URL is not https.
  final secureHttp = SecureHttp();
  final authService = AuthService(http: secureHttp);
  await authService.ready;
  final expenseRepository = UnifiedExpenseRepository();
  final apiClient = ApiClient(authService);
  final financeApi = FinanceApi(apiClient);
  final preferencesService = PreferencesService(financeApi);
  final appLock = AppLockService();
  await appLock.load(); // before runApp so a locked app never flashes its content
  final reminders = ReminderService();
  final voiceService = VoiceService(financeApi, permission: SystemMicPermission());
  final syncService = SyncService(api: apiClient, auth: authService);
  // Ensure local DB is initialized
  await DBProvider().database;
  final budgetRepository = LocalBudgetRepository();
  final incomeRepository = LocalIncomeRepository(), transferRepository = LocalTransferRepository();
  final accountRepository = LocalAccountRepository(), categoryRepository = LocalCategoryRepository();
  final voiceQueue = VoiceQueue(
    repo: LocalVoiceNoteRepository(),
    store: const DiskVoiceStore(),
    parse: voiceService.parse,
    canRun: () => authService.isAuthenticated,
    connectivity: PlusConnectivityHint(),
    onReady: notifyVoiceReady,
    // Dates are read relative to when the note was recorded, not when it is uploaded.
    loadContext: (at) async => buildVoiceContext(
      now: at,
      currency: preferencesService.currency,
      uiLanguage: WidgetsBinding.instance.platformDispatcher.locale.languageCode,
      categories: await categoryRepository.getCategories(),
      accounts: await accountRepository.getAccounts(),
    ),
    autoSave: (n) => autoSaveVoiceNote(n, accounts: accountRepository, categories: categoryRepository, expenses: expenseRepository, incomes: incomeRepository, transfers: transferRepository),
  );
  voiceService.queue = voiceQueue;
  voiceQueue.listen();
  final analyticsService = AnalyticsService();
  final savingGoalRepository = LocalSavingGoalRepository();
  // A successful sync means we are online: send any preference changes made offline.
  syncService.engine.status.addListener(() {
    if (syncService.engine.status.value.state == SyncState.idle) preferencesService.flush();
  });

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => authService),
        Provider<ExpenseRepository>(create: (_) => expenseRepository),
        Provider(create: (_) => apiClient),
        Provider(create: (_) => financeApi),
        ChangeNotifierProvider(create: (_) => preferencesService),
        ChangeNotifierProvider(create: (_) => appLock),
        Provider(create: (_) => reminders),
        ChangeNotifierProvider(create: (_) => voiceService),
        ChangeNotifierProvider<VoiceQueue>(create: (_) => voiceQueue),
        Provider(create: (_) => syncService),
        Provider<SyncEngine>(create: (_) => syncService.engine),
        Provider<IncomeRepository>(create: (_) => LocalIncomeRepository()),
        Provider<LocalAttachmentRepository>(create: (_) => LocalAttachmentRepository()),
        Provider<TransferRepository>(create: (_) => LocalTransferRepository()),
        Provider<AccountRepository>(create: (_) => LocalAccountRepository()),
        Provider<CategoryRepository>(create: (_) => LocalCategoryRepository()),
        Provider<PaymentMethodRepository>(create: (_) => LocalPaymentMethodRepository()),
        Provider<BudgetRepository>(create: (_) => budgetRepository),
        Provider(create: (_) => analyticsService),
        Provider<SavingGoalRepository>(create: (_) => savingGoalRepository),
      ],
      child: const FlowanceApp(),
    ),
  );
}
