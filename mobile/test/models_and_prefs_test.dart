import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  group('Expense category mapping', () {
    test('known category maps to the enum', () {
      final (c, custom) = Expense.parseCategory('food');
      expect(c, ExpenseCategory.food);
      expect(custom, isNull);
    });

    test('custom server category survives a JSON round trip (no silent "other")', () {
      final e = Expense.fromJson({
        'id': '1',
        'amount': '12.50',
        'description': 'dog food',
        'category': 'pets',
        'date': '2026-12-01',
        'paymentMethod': 'card',
        'note': 'n',
        'createdAt': '2026-12-01T00:00:00.000Z',
        'updatedAt': '2026-12-01T00:00:00.000Z',
      });
      expect(e.category, ExpenseCategory.other);
      expect(e.categoryKey, 'pets');
      expect(e.toJson()['category'], 'pets');
      expect(e.toJson()['paymentMethod'], 'card');
      expect(e.copyWith(amount: 3).categoryKey, 'pets');
    });
  });

  group('PreferencesService formatting', () {
    final p = PreferencesService(FinanceApi(ApiClient(AuthService())));
    test('money', () {
      expect(p.currency, 'NPR'); // app default
      expect(p.formatMoney(1234.5), 'Rs 1,234.50');
      expect(p.formatMoney(1234), 'Rs 1,234'); // whole amounts carry no .00
      expect(p.formatMoney(-450), '-Rs 450');
      p.currency = 'USD';
      expect(p.formatMoney(1234.5), '\$1,234.50');
      expect(p.formatMoney(-9), '-\$9');
      p.currency = 'JPY';
      expect(p.formatMoney(1500), '¥1,500');
    });
    test('dates', () {
      final d = DateTime(2026, 3, 7);
      p.dateFormat = 'YYYY-MM-DD';
      expect(p.formatDate(d), '2026-03-07');
      p.dateFormat = 'DD/MM/YYYY';
      expect(p.formatDate(d), '07/03/2026');
      p.dateFormat = 'MM/DD/YYYY';
      expect(p.formatDate(d), '03/07/2026');
    });
  });
}
