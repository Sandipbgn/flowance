import 'dart:io';
import 'package:http/http.dart' as http;
import 'dart:developer' as developer;
import '../constants/api_constants.dart';

/// A utility class for API operations and testing connectivity
class ApiUtils {
  /// Tests the connection to the API
  ///
  /// Returns true if connection is successful, false otherwise
  static Future<bool> testConnection() async {
    try {
      final response = await http
          .get(
            Uri.parse('${ApiConstants.baseUrl}/health'),
            headers: ApiConstants.headers,
          )
          .timeout(const Duration(seconds: 10));

      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      developer.log('API connection test failed: $e');
      return false;
    }
  }

  /// Runs network diagnostics to troubleshoot connection issues
  ///
  /// Tests ping, DNS resolution, and port connectivity to help diagnose
  /// network problems like "No route to host"
  static Future<Map<String, dynamic>> runNetworkDiagnostics() async {
    final results = <String, dynamic>{};
    final serverUri = Uri.parse(ApiConstants.baseUrl);
    final host = serverUri.host;
    final port = serverUri.port;

    developer.log('🔍 Running network diagnostics for $host:$port');

    // Test 1: Can we resolve the hostname?
    try {
      developer.log('Testing DNS resolution for $host');
      final addresses = await InternetAddress.lookup(host);
      final resolvedIp = addresses.first.address;
      results['dns'] = {
        'success': true,
        'resolvedIp': resolvedIp,
      };
      developer.log('✅ DNS resolved $host to $resolvedIp');
    } catch (e) {
      results['dns'] = {'success': false, 'error': e.toString()};
      developer.log('❌ DNS resolution failed: $e');
    }

    // Test 2: Can we open a socket to the server?
    try {
      developer.log('Testing socket connection to $host:$port');
      final socket =
          await Socket.connect(host, port, timeout: const Duration(seconds: 5));
      results['socket'] = {'success': true};
      developer.log('✅ Socket connection successful');
      socket.destroy();
    } catch (e) {
      results['socket'] = {'success': false, 'error': e.toString()};
      developer.log('❌ Socket connection failed: $e');
    }

    // Test 3: Full HTTP request
    try {
      developer.log('Testing HTTP request to ${ApiConstants.baseUrl}/health');
      final response = await http
          .get(
            Uri.parse('${ApiConstants.baseUrl}/health'),
            headers: ApiConstants.headers,
          )
          .timeout(const Duration(seconds: 10));

      results['http'] = {
        'success': response.statusCode >= 200 && response.statusCode < 300,
        'statusCode': response.statusCode,
      };
      developer.log('✅ HTTP request successful: ${response.statusCode}');
    } catch (e) {
      results['http'] = {'success': false, 'error': e.toString()};
      developer.log('❌ HTTP request failed: $e');
    }

    return results;
  }

  /// Formats error messages from HTTP responses
  static String formatErrorMessage(dynamic error) {
    if (error is http.Response) {
      try {
        if (error.statusCode == 401) {
          return 'Authentication error: Your session may have expired. Please log in again.';
        } else if (error.statusCode == 403) {
          return 'Authorization error: You do not have permission to access this resource.';
        } else if (error.statusCode == 404) {
          return 'Resource not found: The requested data could not be found.';
        } else if (error.statusCode >= 500) {
          return 'Server error: Something went wrong on our servers. Please try again later.';
        } else {
          return 'Error ${error.statusCode}: ${error.body}';
        }
      } catch (e) {
        return 'Error ${error.statusCode}';
      }
    } else {
      return 'Network error: ${error.toString()}';
    }
  }
}
