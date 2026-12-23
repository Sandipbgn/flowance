import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import '../constants/currencies.dart';
import 'finance_api.dart';

/// User settings (currency, date format, theme, notification toggles).
/// Local first: changes apply and persist on the phone at once, and are pushed to
/// `/users/preferences` whenever the server is reachable (last write wins).
class PreferencesService extends ChangeNotifier {
  static final _log = Logger('PreferencesService');
  static const _cacheKey = 'preferences';
  static const _pendingKey = 'preferences_pending';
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

  /// Changes not yet accepted by the server (merged; the newest value per key wins).
  Map<String, dynamic> _pending = {};
  bool _flushing = false;
  bool get hasPending => _pending.isNotEmpty;

  Future<void> _savePending(SharedPreferences prefs) =>
      _pending.isEmpty ? prefs.remove(_pendingKey) : prefs.setString(_pendingKey, json.encode(_pending));

  /// Loads the cached copy first (instant, offline-safe), pushes anything still unsent, then refreshes
  /// from the server. Unsent local changes are never overwritten by an older server copy.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheKey);
      if (cached != null) {
        final c = json.decode(cached);
        if (c is Map<String, dynamic>) _apply(c);
        notifyListeners();
      }
      final p = prefs.getString(_pendingKey);
      if (p != null && _pending.isEmpty) {
        final m = json.decode(p);
        if (m is Map<String, dynamic>) _pending = m;
      }
      if (_pending.isNotEmpty && !await flush()) return;
      final fresh = await _api.preferences();
      if (_pending.isNotEmpty) return; // edited while loading: keep the local value
      _apply(fresh);
      await prefs.setString(_cacheKey, json.encode(toJson()));
      notifyListeners();
    } catch (e) {
      _log.warning('Could not refresh preferences: $e');
    }
  }

  /// Applies [changes] locally right away (and remembers them across restarts), then pushes when online.
  /// Returns false when the push did not happen yet; the change stays queued and is sent later (last write wins).
  Future<bool> update(Map<String, dynamic> changes) async {
    _apply(changes);
    notifyListeners();
    for (final e in changes.entries) {
      final v = e.value;
      _pending[e.key] = v is Map && _pending[e.key] is Map ? {..._pending[e.key] as Map, ...v} : v;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey, json.encode(toJson()));
    await _savePending(prefs);
    return flush();
  }

  /// Sends queued changes. Safe to call at any time (e.g. after a successful sync); true when nothing is left.
  Future<bool> flush() async {
    if (_pending.isEmpty) return true;
    if (_flushing) return false;
    _flushing = true;
    try {
      final sent = json.encode(_pending);
      final saved = await _api.updatePreferences(Map<String, dynamic>.from(_pending));
      if (json.encode(_pending) == sent) {
        _pending = {};
        _apply(saved); // the server's merged copy wins when nothing newer was typed meanwhile
        final prefs = await SharedPreferences.getInstance();
        await _savePending(prefs);
        await prefs.setString(_cacheKey, json.encode(toJson()));
        notifyListeners();
        return true;
      }
      return false;
    } catch (e) {
      _log.warning('Saving preferences failed (will retry): $e');
      return false;
    } finally {
      _flushing = false;
    }
  }

  /// Forget everything on logout / account deletion.
  Future<void> reset() async {
    currency = 'NPR';
    dateFormat = 'YYYY-MM-DD';
    theme = 'system';
    budgetAlerts = summaryReminders = true;
    _pending = {};
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey);
    await prefs.remove(_pendingKey);
    notifyListeners();
  }
}
