import '../../models/catalog_models.dart';

class CategoryInUseException implements Exception {
  const CategoryInUseException();
}

class CategoryNameTakenException implements Exception {
  const CategoryNameTakenException();
}

/// Categories in the user's own order (defaults are materialised as rows on first use, see phase4-add-form.md).
abstract class CategoryRepository {
  /// Returns the existing one when [name] (case-insensitive) already exists for [type]. New ones go last.
  Future<Category> createCategory(String name, String type);

  /// Sorted by the user's order (sortOrder, then name).
  Future<List<Category>> getCategories({String? type});
  Future<bool> deleteCategory(String id);

  /// Renames. Throws [CategoryInUseException] when a transaction or budget uses the old name,
  /// [CategoryNameTakenException] when another category of the type has the new name. Null when [id] is gone.
  Future<Category?> renameCategory(String id, String name);

  /// Persists the order of [type]: [orderedIds] first, any others after them in their current order.
  Future<void> reorderCategories(String type, List<String> orderedIds);
}

abstract class PaymentMethodRepository {
  Future<PaymentMethod> createPaymentMethod(String name);
  Future<List<PaymentMethod>> getPaymentMethods();
  Future<bool> deletePaymentMethod(String id);
}
