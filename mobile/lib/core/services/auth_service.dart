import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:developer' as developer;
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/api_constants.dart';
import '../../models/user_model.dart';

class AuthService extends ChangeNotifier {
  User? _currentUser;
  String? _token;
  bool _isLoading = false;

  User? get currentUser => _currentUser;
  String? get token => _token;
  bool get isLoading => _isLoading;
  bool get isAuthenticated => _token != null;

  AuthService() {
    _loadUserFromStorage();
  }

  Future<void> _loadUserFromStorage() async {
    _isLoading = true;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      final userJson = prefs.getString('user');

      if (token != null && userJson != null) {
        _token = token;
        _currentUser = User.fromJson(json.decode(userJson));
      }
    } catch (e) {
      developer.log('Error loading user from storage', error: e.toString());
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _saveUserToStorage() async {
    final prefs = await SharedPreferences.getInstance();

    if (_token != null && _currentUser != null) {
      await prefs.setString('token', _token!);
      await prefs.setString('user', json.encode(_currentUser!.toJson()));
    } else {
      await prefs.remove('token');
      await prefs.remove('user');
    }
  }

  Future<Map<String, dynamic>> register({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required bool dataPrivacyConsent,
  }) async {
    _isLoading = true;
    notifyListeners();

    final url = '${ApiConstants.baseUrl}${ApiConstants.register}';
    developer.log('⬆️ Sending registration request to: $url');

    try {
      developer.log('Registration payload: ${json.encode({
            'firstName': firstName,
            'lastName': lastName,
            'email': email,
            'password': '******', // Masking password in logs
            'dataPrivacyConsent': dataPrivacyConsent,
          })}');

      final response = await http.post(
        Uri.parse(url),
        headers: ApiConstants.headers,
        body: json.encode({
          'firstName': firstName,
          'lastName': lastName,
          'email': email,
          'password': password,
          'dataPrivacyConsent': dataPrivacyConsent,
        }),
      );

      // Log the full API response details
      developer.log('⬇️ REGISTRATION API RESPONSE:');
      developer.log('Status code: ${response.statusCode}');
      developer.log('Headers: ${response.headers}');
      developer.log('Body: ${response.body}');

      if (response.statusCode == 201) {
        final data = json.decode(response.body);
        _token = data['token'];
        _currentUser = User.fromJson(data['user']);
        await _saveUserToStorage();
        return {'success': true};
      } else {
        // Try to parse the error message from the response
        String errorMessage = 'Registration failed. Please try again.';
        try {
          final errorData = json.decode(response.body);
          developer.log('Error data: $errorData');
          if (errorData['message'] != null) {
            // Handle array or string message formats
            if (errorData['message'] is List) {
              errorMessage = errorData['message'][0] ?? errorMessage;
            } else {
              errorMessage = errorData['message'] ?? errorMessage;
            }
          }
        } catch (e) {
          developer.log('Error parsing registration error',
              error: e.toString());
        }

        return {'success': false, 'errorMessage': errorMessage};
      }
    } catch (e) {
      developer.log('❌ NETWORK ERROR: $e', error: e.toString());
      developer.log('❌ TRACE: ${StackTrace.current}');

      String errorMessage = 'Network error: ${e.toString()}';
      // Provide more specific error messages for common network issues
      if (e.toString().contains('SocketException') ||
          e.toString().contains('No route to host')) {
        errorMessage =
            'Cannot connect to server. Please check your network connection and server address.';
      } else if (e.toString().contains('timed out')) {
        errorMessage =
            'Connection timed out. Server may be down or unreachable.';
      }

      return {'success': false, 'errorMessage': errorMessage};
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    _isLoading = true;
    notifyListeners();

    final url = '${ApiConstants.baseUrl}${ApiConstants.login}';
    developer.log('⬆️ Sending login request to: $url');

    try {
      developer.log('Login payload: ${json.encode({
            'email': email,
            'password': '******', // Masking password in logs
          })}');

      final response = await http.post(
        Uri.parse(url),
        headers: ApiConstants.headers,
        body: json.encode({
          'email': email,
          'password': password,
        }),
      );

      // Log detailed API response
      developer.log('⬇️ LOGIN API RESPONSE:');
      developer.log('Status code: ${response.statusCode}');
      developer.log('Headers: ${response.headers}');
      developer.log('Body: ${response.body}');

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        _token = data['token'];
        _currentUser = User.fromJson(data['user']);
        await _saveUserToStorage();
        return {'success': true};
      } else {
        // Try to parse the error message from the response
        String errorMessage = 'Login failed. Please check your credentials.';
        try {
          final errorData = json.decode(response.body);
          developer.log('Error data: $errorData');
          if (errorData['message'] != null) {
            // Handle array or string message formats
            if (errorData['message'] is List) {
              errorMessage = errorData['message'][0] ?? errorMessage;
            } else {
              errorMessage = errorData['message'] ?? errorMessage;
            }
          }
        } catch (e) {
          developer.log('Error parsing login error', error: e.toString());
        }

        return {'success': false, 'errorMessage': errorMessage};
      }
    } catch (e) {
      developer.log('❌ NETWORK ERROR: $e', error: e.toString());
      developer.log('❌ TRACE: ${StackTrace.current}');

      String errorMessage = 'Network error: ${e.toString()}';
      // Provide more specific error messages for common network issues
      if (e.toString().contains('SocketException') ||
          e.toString().contains('No route to host')) {
        errorMessage =
            'Cannot connect to server. Please check your network connection and server address.';
      } else if (e.toString().contains('timed out')) {
        errorMessage =
            'Connection timed out. Server may be down or unreachable.';
      }

      return {'success': false, 'errorMessage': errorMessage};
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    _isLoading = true;
    notifyListeners();

    try {
      _token = null;
      _currentUser = null;
      await _saveUserToStorage();
    } catch (e) {
      developer.log('Logout error', error: e.toString());
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> updateProfile({
    String? firstName,
    String? lastName,
    String? email,
    String? profilePicture,
  }) async {
    if (_token == null) return false;

    _isLoading = true;
    notifyListeners();

    try {
      final response = await http.put(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.updateUser}'),
        headers: ApiConstants.authHeaders(_token!),
        body: json.encode({
          if (firstName != null) 'firstName': firstName,
          if (lastName != null) 'lastName': lastName,
          if (email != null) 'email': email,
          if (profilePicture != null) 'profilePicture': profilePicture,
        }),
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        _currentUser = User.fromJson(data);
        await _saveUserToStorage();
        return true;
      } else {
        developer.log('Update profile failed: ${response.body}');
        return false;
      }
    } catch (e) {
      developer.log('Update profile error', error: e.toString());
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> updatePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (_token == null) return false;

    _isLoading = true;
    notifyListeners();

    try {
      final response = await http.put(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.updatePassword}'),
        headers: ApiConstants.authHeaders(_token!),
        body: json.encode({
          'currentPassword': currentPassword,
          'newPassword': newPassword,
        }),
      );

      return response.statusCode == 200;
    } catch (e) {
      developer.log('Update password error', error: e.toString());
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> updateFinancialGoals(Map<String, dynamic> financialGoals) async {
    if (_token == null) return false;

    _isLoading = true;
    notifyListeners();

    try {
      final response = await http.put(
        Uri.parse('${ApiConstants.baseUrl}/users/financial-goals'),
        headers: ApiConstants.authHeaders(_token!),
        body: json.encode(financialGoals),
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        _currentUser = User.fromJson(data);
        await _saveUserToStorage();
        return true;
      } else {
        developer.log('Update financial goals failed: ${response.body}');
        return false;
      }
    } catch (e) {
      developer.log('Update financial goals error', error: e.toString());
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> checkAuthStatus() async {
    if (_token != null) {
      return true;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');

      if (token != null) {
        _token = token;
        return true;
      }
      return false;
    } catch (e) {
      developer.log('Error checking auth status', error: e.toString());
      return false;
    }
  }

  Future<User?> getUserProfile() async {
    if (_token == null) return null;

    _isLoading = true;
    notifyListeners();

    try {
      final response = await http.get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.user}'),
        headers: ApiConstants.authHeaders(_token!),
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        _currentUser = User.fromJson(data);
        await _saveUserToStorage();
        return _currentUser;
      } else {
        developer.log('Get user profile failed: ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Get user profile error', error: e.toString());
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> testBackendConnection() async {
    try {
      final response = await http.get(
        Uri.parse('${ApiConstants.baseUrl}/health'),
        headers: ApiConstants.headers,
      );

      developer.log(
          'Backend connection test: ${response.statusCode} ${response.body}');

      final bool isSuccess =
          response.statusCode >= 200 && response.statusCode < 300;
      String message = '';

      if (isSuccess) {
        try {
          final data = json.decode(response.body);
          message =
              'Connected successfully. Server version: ${data['version'] ?? 'Unknown'}';
        } catch (e) {
          message = 'Connected successfully.';
        }
      } else {
        message = 'Failed to connect. Status: ${response.statusCode}';
      }

      return {
        'success': isSuccess,
        'message': message,
      };
    } catch (e) {
      developer.log('Backend connection test failed', error: e.toString());
      return {
        'success': false,
        'message': 'Connection error: ${e.toString()}',
      };
    }
  }
}
