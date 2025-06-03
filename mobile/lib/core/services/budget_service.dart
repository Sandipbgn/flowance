import 'dart:convert';
import 'dart:developer' as developer;
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';
import '../../models/budget_model.dart';
import '../../models/expense_model.dart';

class BudgetService {
  // Create a new budget
  Future<Budget?> createBudget({
    required String token,
    required double amount,
    required ExpenseCategory category,
    required int month,
    required int year,
  }) async {
    try {
      developer.log(
          'Creating budget: $amount for ${category.toString().split('.').last} - $month/$year');
      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.budgets}'),
        headers: ApiConstants.authHeaders(token),
        body: jsonEncode({
          'amount': amount,
          'category': category.toString().split('.').last,
          'month': month,
          'year': year,
        }),
      );

      if (response.statusCode == 201) {
        return Budget.fromJson(jsonDecode(response.body));
      } else {
        developer.log(
            'Error creating budget: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error creating budget', error: e.toString());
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

      developer.log('Fetching budgets with filters: $queryParams');
      final uri = Uri.parse('${ApiConstants.baseUrl}${ApiConstants.budgets}')
          .replace(queryParameters: queryParams);

      final response = await http.get(
        uri,
        headers: ApiConstants.authHeaders(token),
      );

      if (response.statusCode == 200) {
        final List<dynamic> jsonData = jsonDecode(response.body);
        return jsonData.map((json) => Budget.fromJson(json)).toList();
      } else {
        developer.log(
            'Error fetching budgets: ${response.statusCode} - ${response.body}');
        return [];
      }
    } catch (e) {
      developer.log('Error fetching budgets', error: e.toString());
      return [];
    }
  }

  // Get a specific budget by ID
  Future<Budget?> getBudgetById({
    required String token,
    required String budgetId,
  }) async {
    try {
      developer.log('Fetching budget by ID: $budgetId');
      final response = await http.get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.budgets}/$budgetId'),
        headers: ApiConstants.authHeaders(token),
      );

      if (response.statusCode == 200) {
        return Budget.fromJson(jsonDecode(response.body));
      } else {
        developer.log(
            'Error fetching budget by ID: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error fetching budget by ID', error: e.toString());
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
      if (category != null) {
        updateData['category'] = category.toString().split('.').last;
      }
      if (month != null) updateData['month'] = month;
      if (year != null) updateData['year'] = year;

      developer.log('Updating budget: $budgetId with data: $updateData');
      final response = await http.put(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.budgets}/$budgetId'),
        headers: ApiConstants.authHeaders(token),
        body: jsonEncode(updateData),
      );

      if (response.statusCode == 200) {
        return Budget.fromJson(jsonDecode(response.body));
      } else {
        developer.log(
            'Error updating budget: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error updating budget', error: e.toString());
      return null;
    }
  }

  // Delete a budget
  Future<bool> deleteBudget({
    required String token,
    required String budgetId,
  }) async {
    try {
      developer.log('Deleting budget: $budgetId');
      final response = await http.delete(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.budgets}/$budgetId'),
        headers: ApiConstants.authHeaders(token),
      );

      if (response.statusCode == 200) {
        return true;
      } else {
        developer.log(
            'Error deleting budget: ${response.statusCode} - ${response.body}');
        return false;
      }
    } catch (e) {
      developer.log('Error deleting budget', error: e.toString());
      return false;
    }
  }
}
