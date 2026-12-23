import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:convert';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../json_safe.dart';
import '../../models/user_model.dart';
import 'local_wipe.dart';
import 'secure_http.dart';
import 'secure_store.dart';

/// Session handling. All traffic goes through [SecureHttp]; login, register, refresh and logout
/// are never auto-retried (see docs/decisions/phase2-mobile.md M2).
class AuthService extends ChangeNotifier {
  static final _logger = Logger('AuthService');
  static const _networkError = 'Could not reach the server. Check your connection and try again.';

  final SecureHttp http;

  /// Called whenever the session ends; wipes everything stored on the device.
  final Future<void> Function() onSignedOut;

  AuthService({SecureHttp? http, Future<void> Function()? onSignedOut})
      : http = http ?? SecureHttp(),
        onSignedOut = onSignedOut ?? wipeLocalData {
    ready; // start loading
  }

  User? _currentUser;
  String? _token;
  String? _refreshToken;
  bool _isLoading = false;
  Future<bool>? _refreshing;

  /// True after the server rejected our refresh token (expired / revoked / reused). The app shell
  /// shows Login, then calls [ackSessionEnded].
  bool sessionEnded = false;

  User? get currentUser => _currentUser;
  String? get token => _token;
  bool get isLoading => _isLoading;
  bool get isAuthenticated => _token != null;

  /// Server's message for the last failed profile/password call (null if none or offline).
  String? lastError;

  String? _message(String body) {
    try {
      final m = (json.decode(body) as Map)['message'];
      if (m == null) return null;
      return m is List ? m.join(', ') : '$m';
    } catch (_) {
      return null;
    }
  }

  /// Completes once the saved session (if any) has been read. main() waits for it
  /// so the app opens on Home, not on Login, for a signed-in user.
  late final Future<void> ready = _loadUserFromStorage();

  Future<void> _loadUserFromStorage() async {
    _isLoading = true;
    notifyListeners();
    try {
      // Older versions kept tokens and the profile (PII) in SharedPreferences: move, then delete.
      final prefs = await SharedPreferences.getInstance();
      for (final k in ['token', 'refreshToken', 'user']) {
        final old = prefs.getString(k);
        if (old != null && await secureStore.read(key: k) == null) await secureStore.write(key: k, value: old);
        await prefs.remove(k);
      }
      final token = await secureStore.read(key: 'token');
      final refresh = await secureStore.read(key: 'refreshToken');
      final userJson = await secureStore.read(key: 'user');
      final user = userJson == null ? null : jObj(json.decode(userJson));
      if (token != null && user != null) {
        _token = token;
        _refreshToken = refresh;
        _currentUser = User.fromJson(user);
      }
    } catch (e) {
      _logger.severe('Error loading user from storage', e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _saveUserToStorage() async {
    if (_token != null && _currentUser != null) {
      await secureStore.write(key: 'token', value: _token);
      if (_refreshToken != null) await secureStore.write(key: 'refreshToken', value: _refreshToken);
      await secureStore.write(key: 'user', value: json.encode(_currentUser!.toJson()));
    } else {
      await secureStore.delete(key: 'token');
      await secureStore.delete(key: 'refreshToken');
      await secureStore.delete(key: 'user');
    }
  }

  /// Reads {token, refreshToken, user} out of an auth response; null if it is not shaped like one.
  bool _adoptSession(String body) {
    final data = jObj(json.decode(body));
    final token = data?['token'], user = jObj(data?['user']);
    if (token is! String || token.isEmpty || user == null) return false;
    _token = token;
    final r = data!['refreshToken'];
    _refreshToken = r is String ? r : null;
    _currentUser = User.fromJson(user);
    return true;
  }

  Future<Map<String, dynamic>?> _authCall(String path, Map<String, Object?> body, String what) async {
    _isLoading = true;
    notifyListeners();
    try {
      final res = await http.send('POST', path, body: json.encode(body));
      _logger.info('$what response status: ${res.statusCode}');
      if (res.statusCode == 201) {
        try {
          if (_adoptSession(res.body)) {
            await _saveUserToStorage();
            return {'success': true};
          }
        } catch (_) {}
        _token = _refreshToken = null;
        _currentUser = null;
        return {'success': false, 'error': '$what succeeded but the response was not understood', 'statusCode': res.statusCode};
      }
      return {'success': false, 'error': _message(res.body) ?? '$what failed', 'statusCode': res.statusCode};
    } on StateError catch (e) {
      _logger.severe('$what blocked: ${e.message}');
      return {'success': false, 'error': 'The app is not configured for a secure connection.', 'statusCode': 0};
    } catch (e) {
      _logger.warning('$what network error: ${e.runtimeType}');
      return {'success': false, 'error': _networkError, 'statusCode': 0};
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> register({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required bool dataPrivacyConsent,
  }) =>
      _authCall(
          '/auth/register',
          {
            'firstName': firstName,
            'lastName': lastName,
            'email': email,
            'password': password,
            'dataPrivacyConsent': dataPrivacyConsent,
          },
          'Registration');

  Future<Map<String, dynamic>?> login({required String email, required String password}) async {
    final r = await _authCall('/auth/login', {'email': email, 'password': password}, 'Login');
    if (r?['success'] == true && _currentUser != null && !_currentUser!.isEmailVerified) {
      // TODO: Remove this bypass once email verification is properly implemented
      _currentUser = _currentUser!.copyWith(isEmailVerified: true);
      await _saveUserToStorage();
    }
    return r;
  }

  /// Ends the session and wipes everything on the device (DB, tokens, caches, temp files).
  /// [tellServer] false when the server already ended it (refresh rejected).
  Future<void> logout({bool tellServer = true}) async {
    _isLoading = true;
    notifyListeners();
    try {
      final t = _token;
      _token = null;
      _refreshToken = null;
      _currentUser = null;
      if (t != null && tellServer) {
        // Best effort: revokes this account's tokens on the server. Offline logout still works locally.
        try {
          await http.send('POST', '/auth/logout', token: t, timeout: const Duration(seconds: 5));
        } catch (_) {}
      }
      await _saveUserToStorage(); // clears token, refresh token and cached profile first
      await onSignedOut();
    } catch (e) {
      _logger.severe('Logout error', e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void ackSessionEnded() => sessionEnded = false;

  Future<bool> _authedJson(String method, String path, Map<String, Object?>? body, void Function(String) onOk) async {
    final res = await http.send(method, path, token: _token, body: body == null ? null : json.encode(body));
    if (res.statusCode == 200) {
      onOk(res.body);
      return true;
    }
    lastError = _message(res.body);
    return false;
  }

  Future<bool> updateProfile({String? firstName, String? lastName, String? phone}) async {
    if (_token == null) return false;
    lastError = null;
    _isLoading = true;
    notifyListeners();
    try {
      final body = {
        if (firstName != null) 'firstName': firstName,
        if (lastName != null) 'lastName': lastName,
        if (phone != null) 'phone': phone,
      };
      final user = <User>[];
      final ok = await _authedJson('PUT', '/users/profile', body, (b) => user.add(User.fromJson(jObj(json.decode(b)) ?? {})));
      if (ok) {
        _currentUser = user.first;
        await _saveUserToStorage();
      }
      return ok;
    } catch (e) {
      _logger.warning('Update profile error: ${e.runtimeType}');
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> updatePassword({required String currentPassword, required String newPassword}) async {
    if (_token == null) return false;
    lastError = null;
    _isLoading = true;
    notifyListeners();
    try {
      return await _authedJson('PUT', '/users/password', {'currentPassword': currentPassword, 'newPassword': newPassword}, (_) {});
    } catch (e) {
      _logger.warning('Update password error: ${e.runtimeType}');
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
      final user = <User>[];
      final ok = await _authedJson('PUT', '/users/financial-goals', financialGoals, (b) => user.add(User.fromJson(jObj(json.decode(b)) ?? {})));
      if (ok) {
        _currentUser = user.first;
        await _saveUserToStorage();
      }
      return ok;
    } catch (e) {
      _logger.warning('Update financial goals error: ${e.runtimeType}');
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> checkAuthStatus() async {
    if (_token != null) return true;
    try {
      final token = await secureStore.read(key: 'token');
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

  /// Exchanges the refresh token for a new access token. Single-flight: concurrent callers share
  /// one request. [staleToken] is the access token the caller's request used; if the token has
  /// already changed since, someone else refreshed and we just say yes.
  /// A refresh the server rejects (expired / revoked / reused) ends the session and wipes the device.
  Future<bool> refreshSession({String? staleToken}) {
    if (staleToken != null && _token != null && _token != staleToken) return Future.value(true);
    return _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);
  }

  Future<bool> _endSession() async {
    sessionEnded = true;
    await logout(tellServer: false);
    return false;
  }

  Future<bool> _doRefresh() async {
    final refresh = _refreshToken;
    if (refresh == null) return _token == null ? Future.value(false) : _endSession();
    try {
      final res = await http.send('POST', '/auth/refresh', body: json.encode({'refreshToken': refresh}));
      if (res.statusCode == 200 || res.statusCode == 201) {
        final data = jObj(json.decode(res.body));
        final t = data?['token'];
        if (t is! String || t.isEmpty) return false;
        _token = t;
        final r = data!['refreshToken'];
        _refreshToken = r is String ? r : refresh;
        await _saveUserToStorage();
        notifyListeners();
        return true;
      }
      if (res.statusCode == 401 || res.statusCode == 403) return _endSession();
      return false;
    } catch (e) {
      _logger.warning('Token refresh failed (offline?): ${e.runtimeType}');
      return false; // keep the session; the user may just be offline
    }
  }

  /// Permanently deletes the account on the server, then wipes the device.
  Future<Map<String, dynamic>> deleteAccount(String password) async {
    if (_token == null) return {'success': false, 'error': 'Not signed in'};
    try {
      final res = await http.send('DELETE', '/users/account', token: _token, body: json.encode({'password': password}));
      if (res.statusCode == 204) {
        await logout(tellServer: false);
        return {'success': true};
      }
      return {'success': false, 'error': _message(res.body) ?? 'Could not delete account'};
    } catch (e) {
      return {'success': false, 'error': _networkError};
    }
  }

  Future<User?> getUserProfile() async {
    if (_token == null) return null;
    _isLoading = true;
    notifyListeners();
    try {
      final res = await http.send('GET', '/users/profile', token: _token);
      final data = res.statusCode == 200 ? jObj(json.decode(res.body)) : null;
      if (data == null) return null;
      _currentUser = User.fromJson(data);
      await _saveUserToStorage();
      return _currentUser;
    } catch (e) {
      _logger.warning('Get user profile error: ${e.runtimeType}');
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}
