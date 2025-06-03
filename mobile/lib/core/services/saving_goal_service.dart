import 'dart:convert';
import 'dart:developer' as developer;
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';
import '../../models/saving_goal_model.dart';

class SavingGoalService {
  // Get all saving goals
  Future<List<SavingGoal>> getSavingGoals({required String token}) async {
    try {
      developer.log('Fetching all saving goals');
      final response = await http.get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.savingGoals}'),
        headers: ApiConstants.authHeaders(token),
      );

      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        return data.map((json) => SavingGoal.fromJson(json)).toList();
      } else {
        developer.log(
            'Error fetching saving goals: ${response.statusCode} - ${response.body}');
        return [];
      }
    } catch (e) {
      developer.log('Error fetching saving goals', error: e.toString());
      return [];
    }
  }

  // Get a saving goal by ID
  Future<SavingGoal?> getSavingGoalById({
    required String token,
    required String goalId,
  }) async {
    try {
      developer.log('Fetching saving goal by ID: $goalId');
      final response = await http.get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.savingGoals}/$goalId'),
        headers: ApiConstants.authHeaders(token),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return SavingGoal.fromJson(data);
      } else {
        developer.log(
            'Error fetching saving goal by ID: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error fetching saving goal by ID', error: e.toString());
      return null;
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
    try {
      developer.log('Creating saving goal: $name - $targetAmount');
      final response = await http.post(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.savingGoals}'),
        headers: ApiConstants.authHeaders(token),
        body: jsonEncode({
          'name': name,
          'targetAmount': targetAmount,
          'targetDate': targetDate.toIso8601String(),
          'currentAmount': initialAmount,
          if (description != null) 'description': description,
          if (iconName != null) 'iconName': iconName,
        }),
      );

      if (response.statusCode == 201) {
        final data = jsonDecode(response.body);
        return SavingGoal.fromJson(data);
      } else {
        developer.log(
            'Error creating saving goal: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error creating saving goal', error: e.toString());
      return null;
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
    try {
      final Map<String, dynamic> updates = {};
      if (name != null) updates['name'] = name;
      if (targetAmount != null) updates['targetAmount'] = targetAmount;
      if (targetDate != null) {
        updates['targetDate'] = targetDate.toIso8601String();
      }
      if (description != null) updates['description'] = description;
      if (iconName != null) updates['iconName'] = iconName;

      developer.log('Updating saving goal: $goalId with data: $updates');
      final response = await http.patch(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.savingGoals}/$goalId'),
        headers: ApiConstants.authHeaders(token),
        body: jsonEncode(updates),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return SavingGoal.fromJson(data);
      } else {
        developer.log(
            'Error updating saving goal: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error updating saving goal', error: e.toString());
      return null;
    }
  }

  // Delete a saving goal
  Future<bool> deleteSavingGoal({
    required String token,
    required String goalId,
  }) async {
    try {
      developer.log('Deleting saving goal: $goalId');
      final response = await http.delete(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.savingGoals}/$goalId'),
        headers: ApiConstants.authHeaders(token),
      );

      if (response.statusCode == 200 || response.statusCode == 204) {
        return true;
      } else {
        developer.log(
            'Error deleting saving goal: ${response.statusCode} - ${response.body}');
        return false;
      }
    } catch (e) {
      developer.log('Error deleting saving goal', error: e.toString());
      return false;
    }
  }

  // Contribute funds to a saving goal
  Future<SavingGoal?> contributeFunds({
    required String token,
    required String goalId,
    required double amount,
  }) async {
    try {
      if (amount <= 0) {
        developer.log('Error: Contribution amount must be greater than zero');
        return null;
      }

      developer.log('Contributing $amount to saving goal: $goalId');
      final response = await http.post(
        Uri.parse(
            '${ApiConstants.baseUrl}${ApiConstants.savingGoals}/$goalId/contribute'),
        headers: ApiConstants.authHeaders(token),
        body: jsonEncode({'amount': amount}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return SavingGoal.fromJson(data);
      } else {
        developer.log(
            'Error contributing to saving goal: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error contributing to saving goal', error: e.toString());
      return null;
    }
  }

  // Withdraw funds from a saving goal
  Future<SavingGoal?> withdrawFunds({
    required String token,
    required String goalId,
    required double amount,
  }) async {
    try {
      if (amount <= 0) {
        developer.log('Error: Withdrawal amount must be greater than zero');
        return null;
      }

      developer.log('Withdrawing $amount from saving goal: $goalId');
      final response = await http.post(
        Uri.parse(
            '${ApiConstants.baseUrl}${ApiConstants.savingGoals}/$goalId/withdraw'),
        headers: ApiConstants.authHeaders(token),
        body: jsonEncode({'amount': amount}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return SavingGoal.fromJson(data);
      } else {
        developer.log(
            'Error withdrawing from saving goal: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      developer.log('Error withdrawing from saving goal', error: e.toString());
      return null;
    }
  }
}
