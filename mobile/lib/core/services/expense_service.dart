import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import '../constants/api_constants.dart';
import '../../models/expense_model.dart';

class ExpenseService {
  static final _logger = Logger('ExpenseService');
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
      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.expensesEndpoint}'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'amount': amount,
          'description': description,
          'category': category.toString().split('.').last,
          'date': date.toIso8601String().split('T').first,
          if (tags != null) 'tags': tags,
        }),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 201) {
        return Expense.fromJson(jsonDecode(response.body));
      }
      return null;
    } catch (e) {
      _logger.severe('Error creating expense', e);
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
        queryParams['startDate'] = startDate.toIso8601String();
      }
      if (endDate != null) {
        queryParams['endDate'] = endDate.toIso8601String();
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

      final uri =
          Uri.parse('${ApiConstants.baseUrl}${ApiConstants.expensesEndpoint}')
              .replace(queryParameters: queryParams);

      final response = await http.get(
        uri,
        headers: {
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 200) {
        final List<dynamic> jsonData = jsonDecode(response.body);
        return jsonData.map((json) => Expense.fromJson(json)).toList();
      }
      return [];
    } catch (e) {
      _logger.severe('Error fetching expenses', e);
      return [];
    }
  }

  // Get a specific expense by ID
  Future<Expense?> getExpenseById({
    required String token,
    required String expenseId,
  }) async {
    try {
      final response = await http.get(
        Uri.parse(
            '${ApiConstants.baseUrl}${ApiConstants.expensesEndpoint}/$expenseId'),
        headers: {
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 200) {
        return Expense.fromJson(jsonDecode(response.body));
      }
      return null;
    } catch (e) {
      _logger.severe('Error fetching expense', e);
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
      if (category != null)
        updateData['category'] = category.toString().split('.').last;
      if (date != null)
        updateData['date'] = date.toIso8601String().split('T').first;
      if (tags != null) updateData['tags'] = tags;

      final response = await http.put(
        Uri.parse(
            '${ApiConstants.baseUrl}${ApiConstants.expensesEndpoint}/$expenseId'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode(updateData),
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      if (response.statusCode == 200) {
        return Expense.fromJson(jsonDecode(response.body));
      }
      return null;
    } catch (e) {
      _logger.severe('Error updating expense', e);
      return null;
    }
  }

  // Delete an expense
  Future<bool> deleteExpense({
    required String token,
    required String expenseId,
  }) async {
    try {
      final response = await http.delete(
        Uri.parse(
            '${ApiConstants.baseUrl}${ApiConstants.expensesEndpoint}/$expenseId'),
        headers: {
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

      return response.statusCode == 200;
    } catch (e) {
      _logger.severe('Error deleting expense', e);
      return false;
    }
  }
}
