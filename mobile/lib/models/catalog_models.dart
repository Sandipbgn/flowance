import 'package:uuid/uuid.dart';
import '../core/json_safe.dart';

/// System defaults that ship in the app, in their initial display order (the quick grid shows the first 7).
/// Names match the server's default rows. See docs/decisions/phase4-add-form.md (2b).
const kDefaultExpenseCategories = [
  'food', 'transportation', 'housing', 'utilities', 'entertainment', 'healthcare', 'personal', //
  'insurance', 'education', 'savings', 'debt', 'other',
];
const kDefaultIncomeCategories = ['salary', 'freelance', 'business', 'investment', 'gift', 'other'];

List<String> defaultCategoryNames(String type) => type == 'income' ? kDefaultIncomeCategories : kDefaultExpenseCategories;

const _ns = '6f1c3a52-9d0e-4b7a-8f21-5a1e2c7d9b40';

/// Same id on every device, so two devices that each materialise `food` push the same row (an upsert, not NAME_TAKEN).
String defaultCategoryId(String type, String name) => const Uuid().v5(_ns, 'category:$type:${name.toLowerCase()}');

/// The Cash account every user starts with (same id on every device, see 4 in the decision doc).
final String kCashAccountId = const Uuid().v5(_ns, 'account:cash');

bool isDefaultCategory(Category c) => c.id == defaultCategoryId(c.type, c.name);

/// A category row. `type` is `income` or `expense`. Defaults are materialised as ordinary rows once (see [defaultCategoryId]).
class Category {
  final String id, name, type;
  final int sortOrder;
  final DateTime createdAt;
  const Category({required this.id, required this.name, required this.type, required this.createdAt, this.sortOrder = 0});

  factory Category.fromJson(Map<String, dynamic> j) => Category(
        id: jStr(j['id']),
        name: jStr(j['name']),
        type: jStr(j['type'], 'expense'),
        sortOrder: jInt(j['sortOrder']),
        createdAt: jDate(j['createdAt']),
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'type': type, 'sortOrder': sortOrder, 'createdAt': createdAt.toIso8601String()};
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
