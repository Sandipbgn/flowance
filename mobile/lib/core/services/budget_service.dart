import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import '../constants/api_constants.dart';
import '../../models/budget_model.dart';
import '../../models/expense_model.dart';

class BudgetService {
  static final _logger = Logger('BudgetService');
  // Create a new budget
  Future<Budget?> createBudget({
    required String token,
    required double amount,
    required ExpenseCategory category,
    required int month,
    required int year,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.budgetsEndpoint}'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'amount': amount,
          'category': category.toString().split('.').last,
          'month': month,
          'year': year,
        }),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 201) {
        return Budget.fromJson(jsonDecode(response.body));
      }
      return null;
    } catch (e) {
      _logger.severe('Error creating budget', e);
      return null;
    }
  }

  // Get all budgets with optional filters
  Future<List<Budget>> getBudgets({
    required String token,
    ExpenseCategory? category,
    int? month,
    int? year,
  }) async {
    try {
      // Build query parameters
      final queryParams = <String, String>{};
      if (category != null) {
        queryParams['category'] = category.toString().split('.').last;
      }
      if (month != null) {
        queryParams['month'] = month.toString();
      }
      if (year != null) {
        queryParams['year'] = year.toString();
      }

      final uri =
          Uri.parse('${ApiConstants.baseUrl}${ApiConstants.budgetsEndpoint}')
              .replace(queryParameters: queryParams);

      final response = await http.get(
        uri,
        headers: {
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 200) {
        final List<dynamic> jsonData = jsonDecode(response.body);
        return jsonData.map((json) => Budget.fromJson(json)).toList();
      }
      return [];
    } catch (e) {
      _logger.severe('Error fetching budgets', e);
      return [];
    }
  }

  // Get a specific budget by ID
  Future<Budget?> getBudgetById({
    required String token,
    required String budgetId,
  }) async {
    try {
      final response = await http.get(
        Uri.parse(
            '${ApiConstants.baseUrl}${ApiConstants.budgetsEndpoint}/$budgetId'),
        headers: {
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 200) {
        return Budget.fromJson(jsonDecode(response.body));
      }
      return null;
    } catch (e) {
      _logger.severe('Error fetching budget', e);
      return null;
    }
  }

  // Update an existing budget
  Future<Budget?> updateBudget({
    required String token,
    required String budgetId,
    double? amount,
    ExpenseCategory? category,
    int? month,
    int? year,
  }) async {
    try {
      // Build the update data
      final updateData = <String, dynamic>{};
      if (amount != null) updateData['amount'] = amount;
      if (category != null)
        updateData['category'] = category.toString().split('.').last;
      if (month != null) updateData['month'] = month;
      if (year != null) updateData['year'] = year;

      final response = await http.put(
        Uri.parse(
            '${ApiConstants.baseUrl}${ApiConstants.budgetsEndpoint}/$budgetId'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode(updateData),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 200) {
        return Budget.fromJson(jsonDecode(response.body));
      }
      return null;
    } catch (e) {
      _logger.severe('Error updating budget', e);
      return null;
    }
  }

  // Delete a budget
  Future<bool> deleteBudget({
    required String token,
    required String budgetId,
  }) async {
    try {
      final response = await http.delete(
        Uri.parse(
            '${ApiConstants.baseUrl}${ApiConstants.budgetsEndpoint}/$budgetId'),
        headers: {
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      return response.statusCode == 200;
    } catch (e) {
      _logger.severe('Error deleting budget', e);
      return false;
    }
  }
}
