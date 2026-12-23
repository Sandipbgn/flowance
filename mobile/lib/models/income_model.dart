import '../core/json_safe.dart';

class Income {
  final String id, description, category;
  final double amount;
  final DateTime date, createdAt, updatedAt;
  final String? receivingMethod, note, tags, accountId;
  const Income({
    required this.id,
    required this.amount,
    required this.description,
    required this.category,
    required this.date,
    this.receivingMethod,
    this.note,
    this.tags,
    this.accountId,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Income.fromJson(Map<String, dynamic> j) => Income(
        id: jStr(j['id']),
        amount: jNum(j['amount']),
        description: jStr(j['description']),
        category: jStr(j['category']),
        date: jDate(j['date']),
        receivingMethod: jStrOrNull(j['receivingMethod']),
        note: jStrOrNull(j['note']),
        tags: jStrOrNull(j['tags']),
        accountId: jStrOrNull(j['accountId']),
        createdAt: jDate(j['createdAt']),
        updatedAt: jDate(j['updatedAt']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'amount': amount,
        'description': description,
        'category': category,
        'date': date.toIso8601String().split('T').first,
        'receivingMethod': receivingMethod,
        'note': note,
        'tags': tags,
        'accountId': accountId,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  Income copyWith({
    double? amount,
    String? description,
    String? category,
    DateTime? date,
    String? receivingMethod,
    String? note,
    String? tags,
    String? accountId,
    bool clearAccount = false,
  }) =>
      Income(
        id: id,
        amount: amount ?? this.amount,
        description: description ?? this.description,
        category: category ?? this.category,
        date: date ?? this.date,
        receivingMethod: receivingMethod ?? this.receivingMethod,
        note: note ?? this.note,
        tags: tags ?? this.tags,
        accountId: clearAccount ? null : (accountId ?? this.accountId),
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
}
