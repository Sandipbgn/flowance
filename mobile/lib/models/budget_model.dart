import '../core/json_safe.dart';
import 'expense_model.dart';

class Budget {
  final String id;
  final double amount;
  final ExpenseCategory category;

  /// Name of a user-created category; when set, [category] is [ExpenseCategory.other].
  final String? customCategory;
  final int month;
  final int year;
  final DateTime createdAt;
  final DateTime updatedAt;

  Budget({
    required this.id,
    required this.amount,
    required this.category,
    this.customCategory,
    required this.month,
    required this.year,
    required this.createdAt,
    required this.updatedAt,
  });

  // Factory constructor to create a Budget from json data
  /// Category as stored/synced: custom name if any, else the enum name.
  String get categoryKey => customCategory ?? category.name;

  factory Budget.fromJson(Map<String, dynamic> json) {
    final (cat, custom) = Expense.parseCategory(jStrOrNull(json['category']));
    return Budget(
      id: jStr(json['id']),
      amount: jNum(json['amount']),
      category: cat,
      customCategory: custom,
      month: jInt(json['month'], 1),
      year: jInt(json['year'], DateTime.now().year),
      createdAt: jDate(json['createdAt']),
      updatedAt: jDate(json['updatedAt']),
    );
  }

  // Convert Budget to json data
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'amount': amount,
      'category': categoryKey,
      'month': month,
      'year': year,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  // Create a copy of Budget with some updated fields
  Budget copyWith({
    String? id,
    double? amount,
    ExpenseCategory? category,
    String? customCategory,
    bool clearCustomCategory = false,
    int? month,
    int? year,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Budget(
      id: id ?? this.id,
      amount: amount ?? this.amount,
      category: category ?? this.category,
      customCategory: clearCustomCategory ? null : (customCategory ?? this.customCategory),
      month: month ?? this.month,
      year: year ?? this.year,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  // Helper method to get the month name
  String get monthName {
    final monthNames = [
      'January', 'February', 'March', 'April', 'May', 'June', 
      'July', 'August', 'September', 'October', 'November', 'December'
    ];
    return monthNames[month - 1]; // Month is 1-indexed
  }
}