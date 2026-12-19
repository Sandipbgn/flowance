import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import '../constants/api_constants.dart';
import '../../models/saving_goal_model.dart';

class SavingGoalService {
  static final _logger = Logger('SavingGoalService');
  final String baseUrl = ApiConstants.baseUrl;

  // Get all saving goals
  Future<List<SavingGoal>> getSavingGoals({required String token}) async {
    final url = '$baseUrl/saving-goals';
    final response = await http.get(
      Uri.parse(url),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
    ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

    if (response.statusCode == 200) {
      final List<dynamic> data = jsonDecode(response.body);
      return data.map((json) => SavingGoal.fromJson(json)).toList();
    } else {
      _logger.warning('Failed to load saving goals: ${response.statusCode}');
      throw Exception('Failed to load saving goals: ${response.body}');
    }
  }

  // Get a saving goal by ID
  Future<SavingGoal?> getSavingGoalById({
    required String token,
    required String goalId,
  }) async {
    final url = '$baseUrl/saving-goals/$goalId';
    final response = await http.get(
      Uri.parse(url),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
    ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return SavingGoal.fromJson(data);
    } else if (response.statusCode == 404) {
      return null;
    } else {
      _logger.warning('Failed to load saving goal: ${response.statusCode}');
      throw Exception('Failed to load saving goal: ${response.body}');
    }
  }

  // Create a new saving goal
  Future<SavingGoal?> createSavingGoal({
    required String token,
    required String name,
    required double targetAmount,
    required DateTime targetDate,
    double initialAmount = 0.0,
    String? iconName,
    String? description,
  }) async {
    final url = '$baseUrl/saving-goals';
    final response = await http.post(
      Uri.parse(url),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({
        'name': name,
        'targetAmount': targetAmount,
        'targetDate': targetDate.toIso8601String(),
        'currentAmount': initialAmount,
        if (description != null) 'description': description,
        if (iconName != null) 'iconName': iconName,
      }),
    ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

    if (response.statusCode == 201) {
      final data = jsonDecode(response.body);
      return SavingGoal.fromJson(data);
    } else {
      _logger.warning('Failed to create saving goal: ${response.statusCode}');
      throw Exception('Failed to create saving goal: ${response.body}');
    }
  }

  // Update a saving goal
  Future<SavingGoal?> updateSavingGoal({
    required String token,
    required String goalId,
    String? name,
    double? targetAmount,
    DateTime? targetDate,
    String? description,
    String? iconName,
  }) async {
    final url = '$baseUrl/saving-goals/$goalId';
    final Map<String, dynamic> updates = {};

    if (name != null) updates['name'] = name;
    if (targetAmount != null) updates['targetAmount'] = targetAmount;
    if (targetDate != null) {
      updates['targetDate'] = targetDate.toIso8601String();
    }
    if (description != null) updates['description'] = description;
    if (iconName != null) updates['iconName'] = iconName;

    final response = await http.patch(
      Uri.parse(url),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode(updates),
    ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return SavingGoal.fromJson(data);
    } else {
      _logger.warning('Failed to update saving goal: ${response.statusCode}');
      throw Exception('Failed to update saving goal: ${response.body}');
    }
  }

  // Delete a saving goal
  Future<bool> deleteSavingGoal({
    required String token,
    required String goalId,
  }) async {
    final url = '$baseUrl/saving-goals/$goalId';
    final response = await http.delete(
      Uri.parse(url),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
    ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

    return response.statusCode == 200 || response.statusCode == 204;
  }

  // Contribute funds to a saving goal
  Future<SavingGoal?> contributeFunds({
    required String token,
    required String goalId,
    required double amount,
  }) async {
    if (amount <= 0) {
      _logger.warning('Invalid contribution amount: $amount');
      throw Exception('Contribution amount must be greater than zero');
    }

    final url = '$baseUrl/saving-goals/$goalId/contribute';
    final response = await http.post(
      Uri.parse(url),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({'amount': amount}),
    ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return SavingGoal.fromJson(data);
    } else {
      _logger.warning(
          'Failed to add funds to saving goal: ${response.statusCode}');
      throw Exception('Failed to add funds to saving goal: ${response.body}');
    }
  }

  // Withdraw funds from a saving goal
  Future<SavingGoal?> withdrawFunds({
    required String token,
    required String goalId,
    required double amount,
  }) async {
    if (amount <= 0) {
      _logger.warning('Invalid withdrawal amount: $amount');
      throw Exception('Withdrawal amount must be greater than zero');
    }

    final url = '$baseUrl/saving-goals/$goalId/withdraw';
    final response = await http.post(
      Uri.parse(url),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({'amount': amount}),
    ).timeout(const Duration(seconds: ApiConstants.receiveTimeout));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return SavingGoal.fromJson(data);
    } else {
      _logger.warning(
          'Failed to withdraw funds from saving goal: ${response.statusCode}');
      throw Exception(
        'Failed to withdraw funds from saving goal: ${response.body}',
      );
    }
  }
}
