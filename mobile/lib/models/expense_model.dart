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
  final DateTime createdAt;
  final DateTime updatedAt;

  Expense({
    required this.id,
    required this.amount,
    required this.description,
    required this.category,
    required this.date,
    this.tags,
    required this.createdAt,
    required this.updatedAt,
  });

  // Factory constructor to create an Expense from json data
  factory Expense.fromJson(Map<String, dynamic> json) {
    return Expense(
      id: json['id'],
      amount: double.parse(json['amount'].toString()),
      description: json['description'],
      category: ExpenseCategory.values.firstWhere(
        (e) => e.toString().split('.').last == json['category'],
        orElse: () => ExpenseCategory.other,
      ),
      date: DateTime.parse(json['date']),
      tags: json['tags'],
      createdAt: DateTime.parse(json['createdAt']),
      updatedAt: DateTime.parse(json['updatedAt']),
    );
  }

  // Convert Expense to json data
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'amount': amount,
      'description': description,
      'category': category.toString().split('.').last,
      'date': date.toIso8601String().split('T').first,
      'tags': tags,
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
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}