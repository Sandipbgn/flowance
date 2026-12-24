import 'package:flowance/core/local/local_attachment_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flowance/core/constants/app_theme.dart';
import 'package:flowance/core/repositories/account_repository.dart';
import 'package:flowance/core/repositories/catalog_repository.dart';
import 'package:flowance/core/repositories/expense_repository.dart';
import 'package:flowance/core/repositories/income_repository.dart';
import 'package:flowance/core/repositories/transfer_repository.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/screens/add/add_transaction_screen.dart';
import 'package:flowance/widgets/category_picker.dart';
import 'support/fake_repos.dart';

void main() {
  group('picker logic', () {
    final all = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j'];
    test('usage ranks by count then recency', () {
      expect(usageOrder(['x', 'y', 'y', 'z', 'x', 'y']), ['y', 'x', 'z']);
      expect(usageOrder(['z', 'x']), ['z', 'x']);
    });
    test('quick items: most used first, default order fills, capped', () {
      expect(quickItems(all, ['h', 'h', 'c'], null, max: 4), ['h', 'c', 'a', 'b']);
      expect(quickItems(all, [], null), all.take(7).toList());
      expect(quickItems(all, ['gone'], null, max: 2), ['a', 'b']);
    });
    test('selected outside the cut replaces the last tile', () {
      expect(quickItems(all, [], 'j', max: 3), ['a', 'b', 'j']);
      expect(quickItems(all, [], 'a', max: 3), ['a', 'b', 'c']);
    });
    test('recent is distinct, newest first, existing only', () {
      expect(recentItems(all, ['c', 'zz', 'a', 'c', 'b'], max: 2), ['c', 'a']);
    });
    test('filter is case-insensitive and keeps the given (user) order', () {
      expect(filterNames(['Beta', 'alpha', 'Gamma', 'ALPHABET'], 'ALP'), ['alpha', 'ALPHABET']);
      expect(filterNames(['b', 'A'], ''), ['b', 'A']);
    });
    test('without history the grid is exactly the user order', () {
      expect(quickItems(['z', 'a', 'm'], const [], null, max: 2), ['z', 'a']);
    });
    test('new name validation', () {
      expect(validateNewName('  ', []), isNotNull);
      expect(validateNewName('x' * 31, []), isNotNull);
      expect(validateNewName(' FOOD ', ['food']), isNotNull);
      expect(validateNewName(' Pets ', ['food']), isNull);
    });
  });

  Future<FakeCategories> pump(WidgetTester t, {double scale = 1, Size size = const Size(390, 844)}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final cats = FakeCategories([for (var i = 0; i < 40; i++) 'cat ${i.toString().padLeft(2, '0')}']);
    await t.pumpWidget(MultiProvider(
      providers: [
        Provider<ExpenseRepository>.value(value: FakeExpenses()),
        Provider<IncomeRepository>.value(value: FakeIncomes()),
        Provider<TransferRepository>.value(value: FakeTransfers()),
        Provider<AccountRepository>.value(value: FakeAccounts()),
        Provider<CategoryRepository>.value(value: cats),
        Provider<PaymentMethodRepository>.value(value: FakePayments(['cash', 'card', 'bank', 'wallet', 'cheque'])),
        Provider<LocalAttachmentRepository>.value(value: FakeAttachmentRepo()),
        ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
        home: const AddTransactionScreen(),
      ),
    ));
    await t.pumpAndSettle();
    return cats;
  }

  testWidgets('40 categories: More sheet, search, select', (t) async {
    await pump(t);
    expect(find.text('Cat 39'), findsNothing); // not in the compact grid
    await t.tap(find.text('More').first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'cat 39');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('pick_cat 39')));
    await t.pumpAndSettle();
    expect(find.text('Cat 39'), findsOneWidget); // now shown in the grid, selected
  });

  testWidgets('no match offers to add a category', (t) async {
    final cats = await pump(t);
    await t.tap(find.text('More').first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Pets');
    await t.pumpAndSettle();
    expect(find.text('No category matches "Pets".'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('pick_create')));
    await t.pumpAndSettle();
    expect(cats.items.map((c) => c.name), contains('Pets'));
    expect(find.text('Pets'), findsOneWidget);
  });

  testWidgets('fits a 320x568 phone at 1.5x text', (t) async {
    await pump(t, scale: 1.5, size: const Size(320, 568));
    expect(tester(t), isNull);
  });
}

Object? tester(WidgetTester t) => t.takeException();
