import 'package:uuid/uuid.dart';
import '../../models/catalog_models.dart';
import '../repositories/catalog_repository.dart';
import 'db_provider.dart';
import 'entity_specs.dart';
import 'local_store.dart';

class LocalCategoryRepository implements CategoryRepository {
  final DBProvider dbProvider;
  final LocalStore _store;
  LocalCategoryRepository({DBProvider? provider})
      : dbProvider = provider ?? DBProvider(),
        _store = LocalStore(provider);

  @override
  Future<Category> createCategory(String name, String type) async {
    final n = name.trim().toLowerCase(); // the server stores (and matches) names lower-cased
    for (final c in await getCategories(type: type)) {
      if (c.name.toLowerCase() == n.toLowerCase()) return c;
    }
    final c = Category(id: const Uuid().v4(), name: n, type: type, createdAt: DateTime.now());
    await _store.create(specCategory, {'id': c.id, 'name': n, 'type': type, 'createdAt': c.createdAt.toIso8601String()});
    return c;
  }

  @override
  Future<List<Category>> getCategories({String? type}) async {
    final rows = await (await dbProvider.database)
        .query('categories', where: type == null ? null : 'type = ?', whereArgs: type == null ? null : [type], orderBy: 'name COLLATE NOCASE');
    return rows.map(Category.fromJson).toList();
  }

  @override
  Future<bool> deleteCategory(String id) => _store.remove(specCategory, id);
}

class LocalPaymentMethodRepository implements PaymentMethodRepository {
  final DBProvider dbProvider;
  final LocalStore _store;
  LocalPaymentMethodRepository({DBProvider? provider})
      : dbProvider = provider ?? DBProvider(),
        _store = LocalStore(provider);

  @override
  Future<PaymentMethod> createPaymentMethod(String name) async {
    final n = name.trim().toLowerCase(); // the server stores (and matches) names lower-cased
    for (final m in await getPaymentMethods()) {
      if (m.name.toLowerCase() == n.toLowerCase()) return m;
    }
    final m = PaymentMethod(id: const Uuid().v4(), name: n, createdAt: DateTime.now());
    await _store.create(specPaymentMethod, {'id': m.id, 'name': n, 'createdAt': m.createdAt.toIso8601String()});
    return m;
  }

  @override
  Future<List<PaymentMethod>> getPaymentMethods() async {
    final rows = await (await dbProvider.database).query('payment_methods', orderBy: 'name COLLATE NOCASE');
    return rows.map(PaymentMethod.fromJson).toList();
  }

  @override
  Future<bool> deletePaymentMethod(String id) => _store.remove(specPaymentMethod, id);
}
