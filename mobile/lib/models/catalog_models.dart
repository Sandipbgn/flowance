import '../core/json_safe.dart';

/// User-created category. `type` is `income` or `expense`. (System defaults ship in the app.)
class Category {
  final String id, name, type;
  final DateTime createdAt;
  const Category({required this.id, required this.name, required this.type, required this.createdAt});

  factory Category.fromJson(Map<String, dynamic> j) => Category(
        id: jStr(j['id']),
        name: jStr(j['name']),
        type: jStr(j['type'], 'expense'),
        createdAt: jDate(j['createdAt']),
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'type': type, 'createdAt': createdAt.toIso8601String()};
}

/// User-created payment method.
class PaymentMethod {
  final String id, name;
  final DateTime createdAt;
  const PaymentMethod({required this.id, required this.name, required this.createdAt});

  factory PaymentMethod.fromJson(Map<String, dynamic> j) =>
      PaymentMethod(id: jStr(j['id']), name: jStr(j['name']), createdAt: jDate(j['createdAt']));

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'createdAt': createdAt.toIso8601String()};
}
