import 'package:flowance/core/constants/app_theme.dart';
import 'package:flowance/core/local/local_attachment_repository.dart';
import 'package:flowance/core/repositories/account_repository.dart';
import 'package:flowance/core/repositories/catalog_repository.dart';
import 'package:flowance/core/repositories/expense_repository.dart';
import 'package:flowance/core/repositories/income_repository.dart';
import 'package:flowance/core/repositories/transfer_repository.dart';
import 'package:flowance/core/routes/app_router.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_repos.dart';

Account _acc(String id, String name) => Account(id: id, name: name);

void main() {
  Object? result = 'unset';
  final amount = find.byKey(const ValueKey('amount_field'));
  final handle = find.byKey(const ValueKey('sheet_handle'));

  Future<void> pump(WidgetTester t, {Size size = const Size(390, 844), double scale = 1, bool dark = false, FakeExpenses? exp, String route = AppRoutes.addExpense, Object? args}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    addTearDown(t.view.resetViewInsets);
    result = 'unset';
    await t.pumpWidget(MultiProvider(
      providers: [
        Provider<ExpenseRepository>.value(value: exp ?? FakeExpenses()),
        Provider<IncomeRepository>.value(value: FakeIncomes()),
        Provider<TransferRepository>.value(value: FakeTransfers()),
        Provider<AccountRepository>.value(value: FakeAccounts([_acc('c', 'Cash'), _acc('b', 'Bank')])),
        Provider<CategoryRepository>.value(value: FakeCategories()),
        Provider<PaymentMethodRepository>.value(value: FakePayments()),
        Provider<LocalAttachmentRepository>.value(value: FakeAttachmentRepo()),
        ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
      ],
      child: MaterialApp(
        theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        onGenerateRoute: AppRouter.onGenerateRoute,
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
        home: Builder(
          builder: (c) => Scaffold(
            body: Center(child: TextButton(key: const ValueKey('open'), onPressed: () async => result = await Navigator.pushNamed(c, route, arguments: args), child: const Text('Home screen'))),
          ),
        ),
      ),
    ));
    await t.tap(find.byKey(const ValueKey('open')));
    await t.pumpAndSettle();
  }

  testWidgets('opens as a bottom sheet over the current screen (it stays in the tree)', (t) async {
    await pump(t);
    expect(find.text('Home screen', skipOffstage: false), findsOneWidget);
    expect(handle, findsOneWidget);
    final top = t.getTopLeft(find.byType(ClipRRect).first).dy;
    expect(top, greaterThan(20), reason: 'the sheet leaves the screen behind it visible at the top');
    expect(t.getRect(find.byType(ClipRRect).first).height / 844, closeTo(0.94, 0.02));
  });

  testWidgets('clean: swiping the header down closes it and returns "no entries added"', (t) async {
    await pump(t);
    await t.fling(handle, const Offset(0, 300), 1500);
    await t.pumpAndSettle();
    expect(handle, findsNothing);
    expect(result, false);
  });

  testWidgets('clean: tapping the scrim and the Close button close it', (t) async {
    await pump(t);
    await t.tapAt(const Offset(195, 20));
    await t.pumpAndSettle();
    expect(handle, findsNothing);
    await t.tap(find.byKey(const ValueKey('open')));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.close));
    await t.pumpAndSettle();
    expect(handle, findsNothing);
  });

  testWidgets('dirty: swipe-down, scrim tap and system back all ask before discarding', (t) async {
    await pump(t);
    await t.enterText(amount, '25');
    await t.pump();
    // swipe down
    await t.fling(handle, const Offset(0, 300), 1500);
    await t.pumpAndSettle();
    expect(find.text('Discard this entry?'), findsOneWidget);
    await t.tap(find.text('Keep editing'));
    await t.pumpAndSettle();
    expect(handle, findsOneWidget);
    // scrim
    await t.tapAt(const Offset(195, 20));
    await t.pumpAndSettle();
    expect(find.text('Discard this entry?'), findsOneWidget);
    await t.tap(find.text('Keep editing'));
    await t.pumpAndSettle();
    // Android back / iOS back gesture
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Discard this entry?'), findsOneWidget);
    await t.tap(find.text('Discard'));
    await t.pumpAndSettle();
    expect(handle, findsNothing);
    expect(result, false);
  });

  testWidgets('switching mode keeps the amount, date and note, and the frame does not move', (t) async {
    await pump(t);
    await t.enterText(amount, '40');
    await t.tap(find.byKey(const ValueKey('date_prev')));
    await t.pump();
    final head = t.getRect(handle);
    final amountPos = t.getTopLeft(amount);
    for (final m in ['Income', 'Transfer', 'Expense']) {
      await t.tap(find.text(m));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(amount).controller!.text, '40');
      expect(t.getRect(handle), head);
      expect(t.getTopLeft(amount), amountPos);
      expect(find.byKey(const ValueKey('date_prev')), findsOneWidget);
      expect(t.takeException(), isNull);
    }
    expect(find.text('Category'), findsOneWidget);
  });

  testWidgets('edit mode uses the same frame with a title in place of the switch', (t) async {
    final e = Expense(id: 'e1', amount: 12, description: 'Lunch', category: ExpenseCategory.food, date: DateTime.now(), createdAt: DateTime.now(), updatedAt: DateTime.now());
    await pump(t, exp: FakeExpenses([e]), route: AppRoutes.editExpense, args: 'e1');
    expect(handle, findsOneWidget);
    expect(find.text('Edit expense'), findsOneWidget);
    expect(find.text('Transfer'), findsNothing);
    expect(find.text('Save changes'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    for (final (name, size, scale) in [('320x568', const Size(320, 568), 1.0), ('430x932', const Size(430, 932), 1.0), ('1.5x text', const Size(360, 640), 1.5), ('landscape', const Size(844, 390), 1.0), ('tablet', const Size(900, 1100), 1.0)])
      testWidgets('no overflow, Save reachable with the keyboard up ($name, ${dark ? 'dark' : 'light'})', (t) async {
        await pump(t, size: size, scale: scale, dark: dark);
        expect(t.takeException(), isNull);
        for (final m in ['Income', 'Transfer', 'Expense']) {
          await t.tap(find.text(m));
          await t.pumpAndSettle();
        }
        await t.tap(amount);
        t.view.viewInsets = FakeViewPadding(bottom: size.height * 0.4 * 3);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final save = find.widgetWithText(ElevatedButton, 'Save');
        expect(t.getRect(save).bottom, lessThanOrEqualTo(size.height * 0.6 + 1));
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        if (size.width >= 900) expect(t.getSize(find.byType(ClipRRect).first).width, lessThanOrEqualTo(720));
      });
  }
}
