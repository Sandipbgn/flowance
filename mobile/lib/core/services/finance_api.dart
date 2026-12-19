import 'api_client.dart';
import '../constants/api_constants.dart';

typedef Json = Map<String, dynamic>;

/// Thin wrappers over the server endpoints that have no local (offline) copy.
/// All methods throw [ApiException] on failure and return decoded JSON.
class FinanceApi {
  final ApiClient _api;
  FinanceApi(this._api);

  List<Json> _list(dynamic v) => (v as List).cast<Json>();
  String _day(DateTime d) => d.toIso8601String().split('T').first;

  // Dashboard / reports / insights
  Future<Json> dashboard({DateTime? from, DateTime? to}) async => await _api.get(
        ApiConstants.dashboard,
        query: {
          if (from != null && to != null) 'from': _day(from),
          if (from != null && to != null) 'to': _day(to),
        },
      );

  /// period: daily | weekly | monthly | yearly
  Future<Json> report(String period, {DateTime? date}) async => await _api.get(
        ApiConstants.reportSummary,
        query: {'period': period, if (date != null) 'date': _day(date)},
      );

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
  }) async =>
      await _api.post(ApiConstants.income, {
        'amount': amount,
        'description': description,
        'category': category,
        'date': _day(date),
        if (receivingMethod != null) 'receivingMethod': receivingMethod,
        if (note != null && note.isNotEmpty) 'note': note,
      });
  Future<Json> updateIncome(String id, Json changes) async =>
      await _api.put('${ApiConstants.income}/$id', changes);
  Future<void> deleteIncome(String id) => _api.delete('${ApiConstants.income}/$id');

  // Categories and payment methods ("type": income | expense)
  Future<List<Json>> categories({String? type}) async => _list(await _api
      .get(ApiConstants.categories, query: {if (type != null) 'type': type}));
  Future<Json> createCategory(String name, String type) async =>
      await _api.post(ApiConstants.categories, {'name': name, 'type': type});
  Future<void> deleteCategory(String id) => _api.delete('${ApiConstants.categories}/$id');

  Future<List<Json>> paymentMethods() async =>
      _list(await _api.get(ApiConstants.paymentMethods));
  Future<Json> createPaymentMethod(String name) async =>
      await _api.post(ApiConstants.paymentMethods, {'name': name});
  Future<void> deletePaymentMethod(String id) =>
      _api.delete('${ApiConstants.paymentMethods}/$id');

  // Preferences: currency, dateFormat, theme (light|dark|system),
  // notifications {budgetAlerts, summaryReminders}
  Future<Json> preferences() async => await _api.get(ApiConstants.preferences);
  Future<Json> updatePreferences(Json changes) async =>
      await _api.put(ApiConstants.preferences, changes);
}
