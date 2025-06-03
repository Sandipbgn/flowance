import 'dart:convert';
import 'dart:developer' as developer;
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';
import '../../models/expense_model.dart';

class ExpenseService {
  // Create a new expense
  Future<Expense?> createExpense({
    required String token,
    required double amount,
    required String description,
    required ExpenseCategory category,
    required DateTime date,
    String? tags,
  }) async {
    try {
      developer.log('Creating expense: $amount - $description');
      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.expenses}'),
        headers: ApiConstants.authHeaders(token),
        body: jsonEncode({
          'amount': amount,
          'description': description,
          'category': category.toString().split('.').last,
          'date': date.toIso8601String().split('T').first,
          if (tags != null) 'tags': tags,
        }),
      );

      if (response.statusCode == 201) {
        return Expense.fromJson(jsonDecode(response.body));
      } else {
        developer.log(
            'Error creating expense: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error creating expense', error: e.toString());
      return null;
    }
  }

  // Get all expenses with optional filters
  Future<List<Expense>> getExpenses({
    required String token,
    ExpenseCategory? category,
    DateTime? startDate,
    DateTime? endDate,
    double? minAmount,
    double? maxAmount,
    String? searchTerm,
  }) async {
    try {
      // Build query parameters
      final queryParams = <String, String>{};
      if (category != null) {
        queryParams['category'] = category.toString().split('.').last;
      }
      if (startDate != null) {
        queryParams['startDate'] = startDate.toIso8601String().split('T')[0];
      }
      if (endDate != null) {
        queryParams['endDate'] = endDate.toIso8601String().split('T')[0];
      }
      if (minAmount != null) {
        queryParams['minAmount'] = minAmount.toString();
      }
      if (maxAmount != null) {
        queryParams['maxAmount'] = maxAmount.toString();
      }
      if (searchTerm != null) {
        queryParams['searchTerm'] = searchTerm;
      }

      developer.log('Fetching expenses with filters: $queryParams');
      final uri = Uri.parse('${ApiConstants.baseUrl}${ApiConstants.expenses}')
          .replace(queryParameters: queryParams);

      final response = await http.get(
        uri,
        headers: ApiConstants.authHeaders(token),
      );

      if (response.statusCode == 200) {
        final List<dynamic> jsonData = jsonDecode(response.body);
        return jsonData.map((json) => Expense.fromJson(json)).toList();
      } else {
        developer.log(
            'Error fetching expenses: ${response.statusCode} - ${response.body}');
        return [];
      }
    } catch (e) {
      developer.log('Error fetching expenses', error: e.toString());
      return [];
    }
  }

  // Get a specific expense by ID
  Future<Expense?> getExpenseById({
    required String token,
    required String expenseId,
  }) async {
    try {
      developer.log('Fetching expense by ID: $expenseId');
      final response = await http.get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.expenses}/$expenseId'),
        headers: ApiConstants.authHeaders(token),
      );

      if (response.statusCode == 200) {
        return Expense.fromJson(jsonDecode(response.body));
      } else {
        developer.log(
            'Error fetching expense by ID: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error fetching expense by ID', error: e.toString());
      return null;
    }
  }

  // Update an existing expense
  Future<Expense?> updateExpense({
    required String token,
    required String expenseId,
    double? amount,
    String? description,
    ExpenseCategory? category,
    DateTime? date,
    String? tags,
  }) async {
    try {
      // Build the update data
      final updateData = <String, dynamic>{};
      if (amount != null) updateData['amount'] = amount;
      if (description != null) updateData['description'] = description;
      if (category != null) {
        updateData['category'] = category.toString().split('.').last;
      }
      if (date != null) {
        updateData['date'] = date.toIso8601String().split('T').first;
      }
      if (tags != null) updateData['tags'] = tags;

      developer.log('Updating expense: $expenseId with data: $updateData');
      final response = await http.put(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.expenses}/$expenseId'),
        headers: ApiConstants.authHeaders(token),
        body: jsonEncode(updateData),
      );

      if (response.statusCode == 200) {
        return Expense.fromJson(jsonDecode(response.body));
      } else {
        developer.log(
            'Error updating expense: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error updating expense', error: e.toString());
      return null;
    }
  }

  // Delete an expense
  Future<bool> deleteExpense({
    required String token,
    required String expenseId,
  }) async {
    try {
      developer.log('Deleting expense: $expenseId');
      final response = await http.delete(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.expenses}/$expenseId'),
        headers: ApiConstants.authHeaders(token),
      );

      if (response.statusCode == 200) {
        return true;
      } else {
        developer.log(
            'Error deleting expense: ${response.statusCode} - ${response.body}');
        return false;
      }
    } catch (e) {
      developer.log('Error deleting expense', error: e.toString());
      return false;
    }
  }
}
