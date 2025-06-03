class ApiConstants {
  // Base URL for development
  // Using localhost with ADB port forwarding for external Android devices
  static const String baseUrl =
      'http://localhost:3000/api'; // Using localhost with ADB port forwarding

  // Alternative configurations:
  // - Android emulator: 'http://10.0.2.2:3000/api'
  // - iOS simulator: 'http://localhost:3000/api'
  // - External device with direct IP (not working): 'http://192.168.18.45:3000/api'
  // - Dev tunnel (not working): 'https://zxt6npgz-3000.inc1.devtunnels.ms/api'

  // Authentication endpoints
  static const String register = '/auth/register';
  static const String login = '/auth/login';
  static const String refreshToken = '/auth/refresh-token';

  // User endpoints
  static const String user = '/users/me';
  static const String updateUser = '/users/me';
  static const String updatePassword = '/users/me/password';

  // Expense endpoints
  static const String expenses = '/expenses';

  // Budget endpoints
  static const String budgets = '/budgets';

  // Saving goal endpoints
  static const String savingGoals = '/saving-goals';

  // Analytics endpoints
  static const String analyticsEndpoint = '/analytics';

  // Default headers for requests
  static Map<String, String> get headers => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      };

  // Headers with authentication token
  static Map<String, String> authHeaders(String token) => {
        ...headers,
        'Authorization': 'Bearer $token',
      };
}
