import '../core/json_safe.dart';
class SavingGoal {
  final String id;
  final String name;
  final double targetAmount;
  final double currentAmount;
  final DateTime targetDate;
  final String? description;
  final String? iconName;
  final DateTime createdAt;
  final DateTime updatedAt;

  SavingGoal({
    required this.id,
    required this.name,
    required this.targetAmount,
    required this.currentAmount,
    required this.targetDate,
    this.description,
    this.iconName,
    required this.createdAt,
    required this.updatedAt,
  });

  // Factory constructor to create a SavingGoal from json data
  factory SavingGoal.fromJson(Map<String, dynamic> json) {
    return SavingGoal(
      id: jStr(json['id']),
      name: jStr(json['name']),
      targetAmount: jNum(json['targetAmount']),
      currentAmount: jNum(json['currentAmount']),
      targetDate: jDate(json['targetDate']),
      description: jStrOrNull(json['description']),
      iconName: jStrOrNull(json['iconName']),
      createdAt: jDate(json['createdAt']),
      updatedAt: jDate(json['updatedAt']),
    );
  }

  // Convert SavingGoal to json data
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'targetAmount': targetAmount,
      'currentAmount': currentAmount,
      'targetDate': targetDate.toIso8601String(),
      if (description != null) 'description': description,
      if (iconName != null) 'iconName': iconName,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  // Create a copy of SavingGoal with some updated fields
  SavingGoal copyWith({
    String? id,
    String? name,
    double? targetAmount,
    double? currentAmount,
    DateTime? targetDate,
    String? description,
    String? iconName,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return SavingGoal(
      id: id ?? this.id,
      name: name ?? this.name,
      targetAmount: targetAmount ?? this.targetAmount,
      currentAmount: currentAmount ?? this.currentAmount,
      targetDate: targetDate ?? this.targetDate,
      description: description ?? this.description,
      iconName: iconName ?? this.iconName,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  // Helper method to calculate progress percentage
  double get progressPercentage {
    if (targetAmount <= 0) return 0;
    return (currentAmount / targetAmount) * 100;
  }

  // Helper method to calculate days remaining
  int get daysRemaining {
    final now = DateTime.now();
    return targetDate.difference(now).inDays;
  }

  // Helper method to determine if goal is achieved
  bool get isAchieved {
    return currentAmount >= targetAmount;
  }

  // Helper method to determine if goal deadline has passed
  bool get isExpired {
    final now = DateTime.now();
    return targetDate.isBefore(now);
  }
}
