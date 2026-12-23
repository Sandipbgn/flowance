import '../../models/catalog_models.dart';

/// User-created categories (system defaults ship in the app).
abstract class CategoryRepository {
  /// Returns the existing one when [name] (case-insensitive) already exists for [type].
  Future<Category> createCategory(String name, String type);
  Future<List<Category>> getCategories({String? type});
  Future<bool> deleteCategory(String id);
}

abstract class PaymentMethodRepository {
  Future<PaymentMethod> createPaymentMethod(String name);
  Future<List<PaymentMethod>> getPaymentMethods();
  Future<bool> deletePaymentMethod(String id);
}
