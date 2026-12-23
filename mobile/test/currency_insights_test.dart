import 'package:flutter_test/flutter_test.dart';
import 'package:flowance/core/constants/currencies.dart';
import 'package:flowance/core/services/analytics_service.dart';
import 'package:flowance/screens/profile/profile_logic.dart';

String f(num n, String code) => formatCurrency(n, currencyFor(code));

void main() {
  test('formatCurrency per currency', () {
    expect(f(1200, 'NPR'), 'Rs 1,200');
    expect(f(100000, 'NPR'), 'Rs 1,00,000');
    expect(f(12345678.5, 'INR'), '₹1,23,45,678.50');
    expect(f(1200, 'USD'), r'$1,200');
    expect(f(1000000, 'USD'), r'$1,000,000');
    expect(f(1234.5, 'EUR'), '€1,234.50');
    expect(f(1234.56, 'JPY'), '¥1,235');
    expect(f(5000000, 'KRW'), '₩5,000,000');
    expect(f(10, 'CHF'), 'CHF 10');
    expect(f(-450, 'NPR'), '-Rs 450');
    expect(f(-0.001, 'USD'), r'$0'); // no "-$0"
    expect(f(double.nan, 'USD'), r'$0');
    expect(f(1, 'XYZ'), 'XYZ 1'); // unknown code
    expect(kCurrencies.length, 22);
  });

  test('delta, savings rate, unusual spending', () {
    expect(AnalyticsService.deltaPercent(150, 100), 50);
    expect(AnalyticsService.deltaPercent(50, 100), -50);
    expect(AnalyticsService.deltaPercent(50, 0), isNull);
    expect(AnalyticsService.savingsRate(1000, 800), 20);
    expect(AnalyticsService.savingsRate(0, 800), isNull);
    expect(AnalyticsService.savingsHint(-5), contains('more than you earned'));
    final cur = {'food': 160.0, 'fun': 150.0, 'rent': 500.0, 'new': 90.0};
    final prev = {'food': 100.0, 'fun': 100.0, 'rent': 500.0};
    // 1.5x exactly is not unusual; a new category has nothing to compare with
    expect(AnalyticsService.unusualCategories(cur, prev), ['food']);
  });

  test('barBuckets per period', () {
    final w = AnalyticsService.barBuckets('weekly', DateTime(2026, 12, 21), DateTime(2026, 12, 27), {'2026-12-22': 5}, {'2026-12-21': 3});
    expect(w.map((b) => b.label).join(), 'MTWTFSS');
    expect(w[1].income, 5);
    expect(w[0].expenses, 3);
    final m = AnalyticsService.barBuckets('monthly', DateTime(2026, 12, 1), DateTime(2026, 12, 31), {}, {'2026-12-01': 1, '2026-12-08': 2, '2026-12-31': 4});
    expect(m.map((b) => b.expenses), [1, 2, 0, 0, 4]);
    final y = AnalyticsService.barBuckets('yearly', DateTime(2026), DateTime(2026, 12, 31), {'2026-03': 9}, {});
    expect(y.length, 12);
    expect(y[2].income, 9);
  });

  test('profile validation and avatar', () {
    expect(validatePhone(''), isNull);
    expect(validatePhone('+977 98-12345678'), isNull);
    expect(validatePhone('123'), isNotNull);
    expect(validatePhone('abc12345678'), isNotNull);
    expect(validateName('  ', 'first name'), 'Enter your first name');
    expect(passwordStrength('short'), 0);
    expect(passwordStrength('abcdefgh'), 1);
    expect(passwordStrength('Abcdefg1'), 2);
    expect(passwordStrength('Abcdefghij1!'), 3);
    expect(initialsOf('sandip', 'b'), 'SB');
    expect(initialsOf('', ''), '?');
    expect(avatarColor('Sandip B'), avatarColor(' sandip b '));
  });
}
