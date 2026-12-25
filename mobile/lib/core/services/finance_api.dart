import 'dart:convert' show jsonEncode;
import '../json_safe.dart';
import '../voice/voice_models.dart';
import 'api_client.dart';
import '../constants/api_constants.dart';

export '../json_safe.dart' show Json;

/// Thin wrappers over the server endpoints that have no local (offline) copy.
/// All methods throw [ApiException] on failure and return decoded JSON.
class FinanceApi {
  final ApiClient _api;
  FinanceApi(this._api);

  List<Json> _list(dynamic v) => jList(v);
  Json _obj(dynamic v) => jObj(v) ?? (throw ApiException(0, 'Unexpected response from server'));
  String _day(DateTime d) => d.toIso8601String().split('T').first;

  // Signed-in devices (server sessions). The current one has `current: true`.
  Future<List<Json>> sessions() async => _list(await _api.get('/auth/sessions'));
  Future<void> revokeSession(String id) => _api.delete('/auth/sessions/$id');
  Future<void> logoutAll() => _api.post('/auth/logout-all', {});

  // Dashboard / reports / insights
  Future<Json> dashboard({DateTime? from, DateTime? to}) async => _obj(await _api.get(
        ApiConstants.dashboard,
        query: {
          if (from != null && to != null) 'from': _day(from),
          if (from != null && to != null) 'to': _day(to),
        },
      ));

  /// period: daily | weekly | monthly | yearly
  Future<Json> report(String period, {DateTime? date}) async => _obj(await _api.get(
        ApiConstants.reportSummary,
        query: {'period': period, if (date != null) 'date': _day(date)},
      ));

  Future<List<Json>> insights() async => _list(await _api.get(ApiConstants.insights));

  // Notifications
  Future<List<Json>> notifications({bool unreadOnly = false}) async => _list(
      await _api.get(ApiConstants.notifications,
          query: {if (unreadOnly) 'unread': 'true'}));
  Future<void> markNotificationRead(String id) =>
      _api.put('${ApiConstants.notifications}/$id/read');
  Future<void> markAllNotificationsRead() =>
      _api.put('${ApiConstants.notifications}/read-all');

  // Income
  Future<List<Json>> incomes() async => _list(await _api.get(ApiConstants.income));
  Future<Json> createIncome({
    required double amount,
    required String description,
    required String category,
    required DateTime date,
    String? receivingMethod,
    String? note,
    String? accountId,
  }) async =>
      _obj(await _api.post(ApiConstants.income, {
        'amount': amount,
        'description': description,
        'category': category,
        'date': _day(date),
        if (receivingMethod != null) 'receivingMethod': receivingMethod,
        if (note != null && note.isNotEmpty) 'note': note,
        if (accountId != null) 'accountId': accountId,
      }));
  Future<Json> updateIncome(String id, Json changes) async =>
      _obj(await _api.put('${ApiConstants.income}/$id', changes));
  Future<void> deleteIncome(String id) => _api.delete('${ApiConstants.income}/$id');

  // Categories and payment methods ("type": income | expense)
  Future<List<Json>> categories({String? type}) async => _list(await _api
      .get(ApiConstants.categories, query: {if (type != null) 'type': type}));
  Future<Json> createCategory(String name, String type) async =>
      _obj(await _api.post(ApiConstants.categories, {'name': name, 'type': type}));
  Future<void> deleteCategory(String id) => _api.delete('${ApiConstants.categories}/$id');

  Future<List<Json>> paymentMethods() async =>
      _list(await _api.get(ApiConstants.paymentMethods));
  Future<Json> createPaymentMethod(String name) async =>
      _obj(await _api.post(ApiConstants.paymentMethods, {'name': name}));
  Future<void> deletePaymentMethod(String id) =>
      _api.delete('${ApiConstants.paymentMethods}/$id');

  // Preferences: currency, dateFormat, theme (light|dark|system),
  // notifications {budgetAlerts, summaryReminders}
  Future<Json> preferences() async => _obj(await _api.get(ApiConstants.preferences));
  Future<Json> updatePreferences(Json changes) async =>
      _obj(await _api.put(ApiConstants.preferences, changes));

  // Accounts (balances are computed by the server). delete throws ApiException(409) when it has history.
  Future<List<Json>> accounts() async => _list(await _api.get(ApiConstants.accounts));
  Future<Json> createAccount(String name, String type, double openingBalance) async =>
      _obj(await _api.post(ApiConstants.accounts, {'name': name, 'type': type, 'openingBalance': openingBalance}));
  Future<Json> updateAccount(String id, Json changes) async =>
      _obj(await _api.put('${ApiConstants.accounts}/$id', changes));
  Future<void> deleteAccount(String id) => _api.delete('${ApiConstants.accounts}/$id');

  // Transfers between accounts (never counted as income or expense)
  Future<List<Json>> transfers({DateTime? from, DateTime? to, String? accountId}) async => _list(
      await _api.get(ApiConstants.transfers, query: {
        if (from != null) 'from': _day(from),
        if (to != null) 'to': _day(to),
        if (accountId != null) 'accountId': accountId,
      }));
  Future<Json> createTransfer({
    required String fromAccountId,
    required String toAccountId,
    required double amount,
    required DateTime date,
    String? note,
  }) async =>
      _obj(await _api.post(ApiConstants.transfers, {
        'fromAccountId': fromAccountId,
        'toAccountId': toAccountId,
        'amount': amount,
        'date': _day(date),
        if (note != null && note.isNotEmpty) 'note': note,
      }));
  Future<Json> updateTransfer(String id, Json changes) async =>
      _obj(await _api.put('${ApiConstants.transfers}/$id', changes));
  Future<void> deleteTransfer(String id) => _api.delete('${ApiConstants.transfers}/$id');

  // Built-in currency list: [{code, symbol, decimals, name}]
  Future<List<Json>> currencies() async => _list(await _api.get(ApiConstants.currencies));

  // Voice notes: GET /voice/status, POST /voice/parse (docs/decisions/phase5-voice.md). Nothing here is ever logged.
  Future<VoiceStatus> voiceStatus() async => VoiceStatus.fromJson(_obj(await _api.get(ApiConstants.voiceStatus)));

  /// [audio] is an m4a (AAC) recording; [context] comes from `buildVoiceContext`. [abort] completing cancels the upload.
  Future<VoiceResult> voiceParse({required List<int> audio, required Map<String, dynamic> context, Future<void>? abort}) async =>
      VoiceResult.fromJson(_obj(await _api.postMultipart(
        ApiConstants.voiceParse,
        fields: {'context': jsonEncode(context)},
        fileField: 'audio',
        fileName: 'voice.m4a',
        contentType: 'audio/mp4',
        bytes: audio,
        abort: abort,
      )));
}
