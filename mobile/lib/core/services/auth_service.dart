import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:logging/logging.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/api_constants.dart';
import '../../models/user_model.dart';

class AuthService extends ChangeNotifier {
  static final _logger = Logger('AuthService');
  // Tokens live in the Keychain / Android Keystore, never in plain SharedPreferences.
  static const _secure = FlutterSecureStorage();

  User? _currentUser;
  String? _token;
  String? _refreshToken;
  bool _isLoading = false;

  User? get currentUser => _currentUser;
  String? get token => _token;
  bool get isLoading => _isLoading;
  bool get isAuthenticated => _token != null;

  /// Server's message for the last failed profile/password call (null if none or offline).
  String? lastError;

  String? _message(String body) {
    try {
      final m = json.decode(body)['message'];
      return m is List ? m.join(', ') : '$m';
    } catch (_) {
      return null;
    }
  }

  /// Completes once the saved session (if any) has been read. main() waits for it
  /// so the app opens on Home, not on Login, for a signed-in user.
  late final Future<void> ready = _loadUserFromStorage();

  AuthService() {
    ready; // start loading
  }

  Future<void> _loadUserFromStorage() async {
    _isLoading = true;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      var token = await _secure.read(key: 'token');
      var refresh = await _secure.read(key: 'refreshToken');
      // One-time move of tokens that older versions kept in SharedPreferences.
      if (token == null && prefs.getString('token') != null) {
        token = prefs.getString('token');
        refresh = prefs.getString('refreshToken');
        await _secure.write(key: 'token', value: token);
        if (refresh != null) await _secure.write(key: 'refreshToken', value: refresh);
      }
      await prefs.remove('token');
      await prefs.remove('refreshToken');
      final userJson = prefs.getString('user');

      if (token != null && userJson != null) {
        _token = token;
        _refreshToken = refresh;
        _currentUser = User.fromJson(json.decode(userJson));
      }
    } catch (e) {
      _logger.severe('Error loading user from storage', e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _saveUserToStorage() async {
    final prefs = await SharedPreferences.getInstance();

    if (_token != null && _currentUser != null) {
      await _secure.write(key: 'token', value: _token);
      if (_refreshToken != null) {
        await _secure.write(key: 'refreshToken', value: _refreshToken);
      }
      await prefs.setString('user', json.encode(_currentUser!.toJson()));
    } else {
      await _secure.delete(key: 'token');
      await _secure.delete(key: 'refreshToken');
      await prefs.remove('user');
    }
  }

  Future<Map<String, dynamic>?> register({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required bool dataPrivacyConsent,
  }) async {
    _isLoading = true;
    notifyListeners();

    try {
      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}/auth/register'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'firstName': firstName,
          'lastName': lastName,
          'email': email,
          'password': password,
          'dataPrivacyConsent': dataPrivacyConsent,
        }),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      _logger.info('Registration response status: ${response.statusCode}');

      if (response.statusCode == 201) {
        try {
          final data = json.decode(response.body);
          _token = data['token'];
          _refreshToken = data['refreshToken'];
          _currentUser = User.fromJson(data['user']);
          await _saveUserToStorage();
          return {'success': true};
        } catch (e) {
          _logger.severe('Error parsing successful registration response', e);
          return {
            'success': false,
            'error': 'Registration successful but failed to parse response',
            'statusCode': response.statusCode,
          };
        }
      } else {
        try {
          final errorData = json.decode(response.body);
          _logger.warning('Registration failed with error: $errorData');
          return {
            'success': false,
            'error': errorData['message'] ?? 'Registration failed',
            'statusCode': response.statusCode,
          };
        } catch (e) {
          _logger.warning(
              'Registration failed - could not parse error response', e);
          return {
            'success': false,
            'error': 'Registration failed',
            'statusCode': response.statusCode,
          };
        }
      }
    } catch (e) {
      _logger.severe('Registration network error', e);
      return {
        'success': false,
        'error': 'Network error: $e',
        'statusCode': 0,
      };
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> login({
    required String email,
    required String password,
  }) async {
    _isLoading = true;
    notifyListeners();

    try {
      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'email': email,
          'password': password,
        }),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      _logger.info('Login response status: ${response.statusCode}');

      if (response.statusCode == 201) {
        try {
          final data = json.decode(response.body);
          _token = data['token'];
          _refreshToken = data['refreshToken'];
          _currentUser = User.fromJson(data['user']);

          // TODO: Remove this bypass once email verification is properly implemented
          if (_currentUser != null && !_currentUser!.isEmailVerified) {
            _logger.warning(
                'Bypassing email verification check for user: ${_currentUser!.email}');
            _currentUser = _currentUser!.copyWith(isEmailVerified: true);
          }

          await _saveUserToStorage();
          return {'success': true};
        } catch (e) {
          _logger.severe('Error parsing successful login response', e);
          return {
            'success': false,
            'error': 'Login successful but failed to parse response',
            'statusCode': response.statusCode,
          };
        }
      } else {
        try {
          final errorData = json.decode(response.body);
          _logger.warning('Login failed with error: $errorData');
          return {
            'success': false,
            'error': errorData['message'] ?? 'Login failed',
            'statusCode': response.statusCode,
          };
        } catch (e) {
          _logger.warning('Login failed - could not parse error response', e);
          return {
            'success': false,
            'error': 'Login failed',
            'statusCode': response.statusCode,
          };
        }
      }
    } catch (e) {
      _logger.severe('Login network error', e);
      return {
        'success': false,
        'error': 'Network error: $e',
        'statusCode': 0,
      };
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    _isLoading = true;
    notifyListeners();

    try {
      if (_token != null) {
        // Best effort: revokes this account's tokens on the server. Offline logout still works locally.
        try {
          await http
              .post(Uri.parse('${ApiConstants.baseUrl}/auth/logout'),
                  headers: {'Authorization': 'Bearer $_token'})
              .timeout(const Duration(seconds: 5));
        } catch (_) {}
      }
      _token = null;
      _refreshToken = null;
      _currentUser = null;
      await _saveUserToStorage();
    } catch (e) {
      _logger.severe('Logout error', e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> updateProfile({
    String? firstName,
    String? lastName,
    String? phone,
  }) async {
    if (_token == null) return false;
    lastError = null;

    _isLoading = true;
    notifyListeners();

    try {
      final response = await http.put(
        Uri.parse('${ApiConstants.baseUrl}/users/profile'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_token',
        },
        body: json.encode({
          if (firstName != null) 'firstName': firstName,
          if (lastName != null) 'lastName': lastName,
          if (phone != null) 'phone': phone,
        }),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        _currentUser = User.fromJson(data);
        await _saveUserToStorage();
        return true;
      } else {
        lastError = _message(response.body);
        return false;
      }
    } catch (e) {
      _logger.severe('Update profile error', e);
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
    lastError = null;

    _isLoading = true;
    notifyListeners();

    try {
      final response = await http.put(
        Uri.parse('${ApiConstants.baseUrl}/users/password'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_token',
        },
        body: json.encode({
          'currentPassword': currentPassword,
          'newPassword': newPassword,
        }),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode != 200) lastError = _message(response.body);
      return response.statusCode == 200;
    } catch (e) {
      _logger.severe('Update password error', e);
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
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_token',
        },
        body: json.encode(financialGoals),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        _currentUser = User.fromJson(data);
        await _saveUserToStorage();
        return true;
      } else {
        return false;
      }
    } catch (e) {
      _logger.severe('Update financial goals error', e);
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
      final token = await _secure.read(key: 'token');

      if (token != null) {
        _token = token;
        return true;
      }
      return false;
    } catch (e) {
      _logger.severe('Error checking auth status', e);
      return false;
    }
  }

  /// Exchanges the stored refresh token for a new access token.
  /// Returns false (and logs the user out) if the refresh token is no longer valid.
  Future<bool> refreshSession() async {
    final refresh = _refreshToken;
    if (refresh == null) return false;
    try {
      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.refreshToken}'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'refreshToken': refresh}),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));
      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = json.decode(response.body);
        _token = data['token'];
        _refreshToken = data['refreshToken'] ?? refresh;
        await _saveUserToStorage();
        notifyListeners();
        return true;
      }
      if (response.statusCode == 401) await logout();
      return false;
    } catch (e) {
      _logger.warning('Token refresh failed (offline?)', e);
      return false; // keep the session; the user may just be offline
    }
  }

  /// Permanently deletes the account on the server, then clears local session data.
  Future<Map<String, dynamic>> deleteAccount(String password) async {
    if (_token == null) return {'success': false, 'error': 'Not signed in'};
    try {
      final response = await http.delete(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.deleteAccount}'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_token',
        },
        body: json.encode({'password': password}),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));
      if (response.statusCode == 204) {
        await logout();
        return {'success': true};
      }
      final err = json.decode(response.body);
      return {'success': false, 'error': err['message'] ?? 'Could not delete account'};
    } catch (e) {
      return {'success': false, 'error': 'Network error: $e'};
    }
  }

  Future<User?> getUserProfile() async {
    if (_token == null) return null;

    _isLoading = true;
    notifyListeners();

    try {
      final response = await http.get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.user}'),
        headers: {
          'Authorization': 'Bearer $_token',
        },
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        _currentUser = User.fromJson(data);
        await _saveUserToStorage();
        return _currentUser;
      } else {
        return null;
      }
    } catch (e) {
      _logger.severe('Get user profile error', e);
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}
