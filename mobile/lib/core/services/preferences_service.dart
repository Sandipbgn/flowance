import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import '../constants/currencies.dart';
import 'finance_api.dart';

/// User settings (currency, date format, theme, notification toggles).
/// Source of truth is the server (`/users/preferences`); a copy is cached
/// locally so the app themes and formats correctly offline.
class PreferencesService extends ChangeNotifier {
  static final _log = Logger('PreferencesService');
  static const _cacheKey = 'preferences';
  static const dateFormats = ['YYYY-MM-DD', 'DD/MM/YYYY', 'MM/DD/YYYY'];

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

  Currency get currencyInfo => currencyFor(currency);

  /// Symbol of the chosen currency, e.g. "Rs" or "\$".
  String get symbol => currencyInfo.symbol;

  /// e.g. "$1,234.50", "Rs 1,200", "₹1,00,000" using the chosen currency.
  String formatMoney(num amount) => formatCurrency(amount, currencyInfo);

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
    final c = j['currency'];
    if (c is String && c.isNotEmpty) currency = c;
    final df = j['dateFormat'], th = j['theme'];
    if (df is String && dateFormats.contains(df)) dateFormat = df;
    if (th is String && const ['light', 'dark', 'system'].contains(th)) theme = th;
    final n = j['notifications'];
    if (n is Map) {
      if (n['budgetAlerts'] is bool) budgetAlerts = n['budgetAlerts'];
      if (n['summaryReminders'] is bool) summaryReminders = n['summaryReminders'];
    }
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
        final c = json.decode(cached);
        if (c is Map<String, dynamic>) _apply(c);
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
