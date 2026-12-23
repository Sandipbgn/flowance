import '../core/json_safe.dart';
enum ExpenseCategory {
  housing,
  transportation,
  food,
  utilities,
  insurance,
  healthcare,
  personal,
  entertainment,
  education,
  savings,
  debt,
  other
}

class Expense {
  final String id;
  final double amount;
  final String description;
  final ExpenseCategory category;
  final DateTime date;
  final String? tags;
  final String? paymentMethod;
  final String? note;
  final String? accountId;

  /// Name of a user-created (server-side) category. When set, [category] is
  /// [ExpenseCategory.other] and this is what gets synced.
  final String? customCategory;
  final DateTime createdAt;
  final DateTime updatedAt;

  Expense({
    required this.id,
    required this.amount,
    required this.description,
    required this.category,
    required this.date,
    this.tags,
    this.paymentMethod,
    this.note,
    this.accountId,
    this.customCategory,
    required this.createdAt,
    required this.updatedAt,
  });

  /// Category as stored/synced: custom name if any, else the enum name.
  String get categoryKey => customCategory ?? category.name;

  /// Maps a stored category string to (enum, customName).
  static (ExpenseCategory, String?) parseCategory(String? raw) {
    for (final e in ExpenseCategory.values) {
      if (e.name == raw) return (e, null);
    }
    return (ExpenseCategory.other, (raw == null || raw.isEmpty) ? null : raw);
  }

  // Factory constructor to create an Expense from json data
  factory Expense.fromJson(Map<String, dynamic> json) {
    final (cat, custom) = parseCategory(jStrOrNull(json['category']));
    return Expense(
      id: jStr(json['id']),
      amount: jNum(json['amount']),
      description: jStr(json['description']),
      category: cat,
      customCategory: custom,
      date: jDate(json['date']),
      tags: jStrOrNull(json['tags']),
      paymentMethod: jStrOrNull(json['paymentMethod']),
      note: jStrOrNull(json['note']),
      accountId: jStrOrNull(json['accountId']),
      createdAt: jDate(json['createdAt']),
      updatedAt: jDate(json['updatedAt']),
    );
  }

  // Convert Expense to json data
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'amount': amount,
      'description': description,
      'category': categoryKey,
      'date': date.toIso8601String().split('T').first,
      'tags': tags,
      'paymentMethod': paymentMethod,
      'note': note,
      'accountId': accountId,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  // Create a copy of Expense with some updated fields
  Expense copyWith({
    String? id,
    double? amount,
    String? description,
    ExpenseCategory? category,
    DateTime? date,
    String? tags,
    String? paymentMethod,
    String? note,
    String? accountId,
    bool clearAccount = false,
    String? customCategory,
    bool clearCustomCategory = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Expense(
      id: id ?? this.id,
      amount: amount ?? this.amount,
      description: description ?? this.description,
      category: category ?? this.category,
      date: date ?? this.date,
      tags: tags ?? this.tags,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      note: note ?? this.note,
      accountId: clearAccount ? null : (accountId ?? this.accountId),
      customCategory:
          clearCustomCategory ? null : (customCategory ?? this.customCategory),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}