class ApiConstants {
  // Base URL. Defaults to the production API; point a debug build at a local server with
  // `--dart-define=API_BASE_URL=http://<your-computer-ip>:3200` (release builds must be https).
  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://flowanceeapi.syntaxkitchen.com',
  );

  // Authentication endpoints
  static const String login = '/auth/login';
  static const String register = '/auth/register';
  static const String forgotPassword = '/auth/forgot-password';
  static const String resetPassword = '/auth/reset-password';
  static const String refreshToken = '/auth/refresh';
  static const String logout = '/auth/logout';

  // User endpoints
  static const String user = '/users/profile';
  static const String updateUser = '/users/profile';
  static const String updatePassword = '/users/password';
  static const String preferences = '/users/preferences';
  static const String deleteAccount = '/users/account';

  // Finance endpoints
  static const String income = '/income';
  static const String categories = '/categories';
  static const String paymentMethods = '/payment-methods';
  static const String dashboard = '/dashboard';
  static const String reportSummary = '/reports/summary';
  static const String notifications = '/notifications';

  // Accounts, transfers, currencies
  static const String accounts = '/accounts';
  static const String transfers = '/transfers';
  static const String currencies = '/meta/currencies';

  // Voice notes (phase 5)
  static const String voiceStatus = '/voice/status';
  static const String voiceParse = '/voice/parse';

  // Budget endpoints
  static const String budgets = '/budgets';
  static const String budgetById = '/budgets/'; // Append budget ID
  static const String budgetCategories = '/budgets/categories';
  static const String budgetsEndpoint = '/budgets'; // Added for compatibility

  // Expense endpoints
  static const String expenses = '/expenses';
  static const String expenseById = '/expenses/'; // Append expense ID
  static const String expenseCategories = '/expenses/categories';
  static const String expenseReports = '/expenses/reports';
  static const String expensesEndpoint = '/expenses'; // Added for compatibility

  // Insights endpoints
  static const String insights = '/insights';
  static const String spendingTrends = '/insights/spending-trends';
  static const String savingGoals = '/insights/saving-goals';
  static const String financialHealth = '/insights/financial-health';
  static const String analyticsEndpoint =
      '/analytics'; // Added for compatibility

  // Default headers
  static const Map<String, String> headers = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  // Timeout durations (in seconds)
  static const int connectTimeout = 15;
  static const int receiveTimeout = 15;
}
