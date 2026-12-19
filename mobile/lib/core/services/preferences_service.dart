import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'finance_api.dart';

/// User settings (currency, date format, theme, notification toggles).
/// Source of truth is the server (`/users/preferences`); a copy is cached
/// locally so the app themes and formats correctly offline.
class PreferencesService extends ChangeNotifier {
  static final _log = Logger('PreferencesService');
  static const _cacheKey = 'preferences';
  static const dateFormats = ['YYYY-MM-DD', 'DD/MM/YYYY', 'MM/DD/YYYY'];
  static const currencies = ['NPR', 'INR', 'USD', 'EUR', 'GBP', 'AUD', 'CAD', 'JPY'];
  static const _symbols = {
    'USD': '\$', 'EUR': '€', 'GBP': '£', 'INR': '₹', 'NPR': 'Rs ', 'AUD': 'A\$', 'CAD': 'C\$', 'JPY': '¥',
  };

  final FinanceApi _api;
  PreferencesService(this._api);

  String currency = 'NPR';
  String dateFormat = 'YYYY-MM-DD';
  String theme = 'system'; // light | dark | system
  bool budgetAlerts = true;
  bool summaryReminders = true;

  ThemeMode get themeMode => switch (theme) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  /// e.g. "$1,234.50" using the chosen currency.
  String formatMoney(num amount) {
    final symbol = _symbols[currency] ?? '$currency ';
    final whole0 = currency == 'JPY' || amount == amount.roundToDouble(); // 450 shows as 450, 450.5 as 450.50
    final fixed = amount.abs().toStringAsFixed(whole0 ? 0 : 2);
    final parts = fixed.split('.');
    final whole = parts[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    return '${amount < 0 ? '-' : ''}$symbol$whole${parts.length > 1 ? '.${parts[1]}' : ''}';
  }

  String formatDate(DateTime d) {
    final dd = d.day.toString().padLeft(2, '0');
    final mm = d.month.toString().padLeft(2, '0');
    return switch (dateFormat) {
      'DD/MM/YYYY' => '$dd/$mm/${d.year}',
      'MM/DD/YYYY' => '$mm/$dd/${d.year}',
      _ => '${d.year}-$mm-$dd',
    };
  }

  void _apply(Map<String, dynamic> j) {
    currency = j['currency'] ?? currency;
    dateFormat = j['dateFormat'] ?? dateFormat;
    theme = j['theme'] ?? theme;
    final n = j['notifications'] as Map<String, dynamic>?;
    budgetAlerts = n?['budgetAlerts'] ?? budgetAlerts;
    summaryReminders = n?['summaryReminders'] ?? summaryReminders;
  }

  Map<String, dynamic> toJson() => {
        'currency': currency,
        'dateFormat': dateFormat,
        'theme': theme,
        'notifications': {'budgetAlerts': budgetAlerts, 'summaryReminders': summaryReminders},
      };

  /// Loads the cached copy first (instant, offline-safe), then refreshes from the server.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheKey);
      if (cached != null) {
        _apply(json.decode(cached));
        notifyListeners();
      }
      final fresh = await _api.preferences();
      _apply(fresh);
      await prefs.setString(_cacheKey, json.encode(toJson()));
      notifyListeners();
    } catch (e) {
      _log.warning('Could not refresh preferences: $e');
    }
  }

  /// Applies [changes] locally right away, then saves to the server.
  /// Returns false (keeping the local change cached) if the server call fails.
  Future<bool> update(Map<String, dynamic> changes) async {
    _apply(changes);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey, json.encode(toJson()));
    try {
      _apply(await _api.updatePreferences(changes));
      return true;
    } catch (e) {
      _log.warning('Saving preferences failed: $e');
      return false;
    }
  }

  /// Forget everything on logout / account deletion.
  Future<void> reset() async {
    currency = 'NPR';
    dateFormat = 'YYYY-MM-DD';
    theme = 'system';
    budgetAlerts = summaryReminders = true;
    (await SharedPreferences.getInstance()).remove(_cacheKey);
    notifyListeners();
  }
}
