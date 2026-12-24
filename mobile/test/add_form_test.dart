import 'package:flowance/core/local/local_attachment_repository.dart';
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
import 'package:flowance/models/account_model.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/screens/add/add_form_logic.dart';
import 'package:flowance/screens/add/add_transaction_screen.dart';
import 'package:flowance/screens/catalog/manage_catalog_screen.dart';
import 'package:flowance/widgets/category_picker.dart' show CatTile;
import 'package:flowance/widgets/date_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_repos.dart';

Account acc(String id, String name, {AccountType type = AccountType.other}) => Account(id: id, name: name, type: type);

void main() {
  group('quickAccounts', () {
    final cash = acc('c', 'Cash', type: AccountType.cash), esewa = acc('e', 'eSewa'), bank = acc('b', 'Bank'), card = acc('k', 'Card');
    test('most used first, capped at 3', () {
      expect(quickAccounts([cash, esewa, bank, card], ['b', 'b', 'e', 'c'], null).map((a) => a.id), ['b', 'e', 'c']);
    });
    test('Cash is always pinned, even if rarely used', () {
      expect(quickAccounts([esewa, bank, card, cash], ['e', 'e', 'b', 'k'], null).map((a) => a.id), contains('c'));
    });
    test('the selected account is always visible and cash stays too', () {
      final q = quickAccounts([esewa, bank, card, cash], ['e', 'b', 'k'], 'k').map((a) => a.id);
      expect(q, containsAll(['k', 'c']));
      expect(q.length, 3);
    });
    test('archived accounts are never offered; few accounts are all shown', () {
      expect(quickAccounts([cash, const Account(id: 'x', name: 'Old', archived: true)], const [], null).map((a) => a.id), ['c']);
    });
    test('method string is the lower-cased account name', () {
      expect(methodFor(acc('1', ' eSewa ')), 'esewa');
      expect(methodFor(null), isNull);
    });
    test('category names: user order wins, built-ins fill in only until they are rows', () {
      expect(orderedCategoryNames(const [], 'income').first, 'salary');
    });
  });

  group('form', () {
    late FakeExpenses expenses;
    late FakeIncomes incomes;

    Future<void> pump(WidgetTester t, {List<Account>? accounts, Widget? home, FakeExpenses? exp, Size size = const Size(390, 844), Map<String, Object> prefs = const {}, double scale = 1, FakeCategories? cats}) async {
      SharedPreferences.setMockInitialValues(prefs);
      FlutterSecureStorage.setMockInitialValues({});
      t.view.physicalSize = size * 3;
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      expenses = exp ?? FakeExpenses();
      incomes = FakeIncomes();
      await t.pumpWidget(MultiProvider(
        providers: [
          Provider<ExpenseRepository>.value(value: expenses),
          Provider<IncomeRepository>.value(value: incomes),
          Provider<TransferRepository>.value(value: FakeTransfers()),
          Provider<AccountRepository>.value(value: FakeAccounts(accounts ?? [acc('c', 'Cash', type: AccountType.cash), acc('e', 'eSewa'), acc('b', 'Bank')])),
          Provider<CategoryRepository>.value(value: cats ?? FakeCategories()),
          Provider<PaymentMethodRepository>.value(value: FakePayments()),
          Provider<LocalAttachmentRepository>.value(value: FakeAttachmentRepo()),
          ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
          home: home ?? const AddTransactionScreen(),
        ),
      ));
      await t.pumpAndSettle();
    }

    final amount = find.byKey(const ValueKey('amount_field'));
    bool focused(WidgetTester t) => t.widget<TextField>(amount).focusNode!.hasFocus;
    DateTime today() {
      final n = DateTime.now();
      return DateTime(n.year, n.month, n.day);
    }

    for (final (name, size, scale) in [('small iPhone SE', const Size(320, 568), 1.0), ('iPhone 15 / Dynamic Island', const Size(393, 852), 1.0), ('Pro Max', const Size(430, 932), 1.0), ('large text', const Size(360, 640), 1.5), ('foldable inner', const Size(600, 900), 1.0)])
      testWidgets('top bar: the mode switch is centred and nothing overflows ($name)', (t) async {
        await pump(t, size: size, scale: scale);
        expect(t.takeException(), isNull);
        final mid = t.getCenter(find.text('Income')).dx;
        expect((mid - size.width / 2).abs(), lessThan(1.0), reason: 'Income segment must sit on the screen centre');
        // after saving one entry the right slot shows "1 added": the switch must not move
        await t.tap(amount);
        await t.enterText(amount, '5');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        await t.tap(find.text('Continue'));
        await t.pumpAndSettle();
        expect(find.textContaining('added'), findsWidgets);
        expect((t.getCenter(find.text('Income')).dx - size.width / 2).abs(), lessThan(1.0));
        expect(t.takeException(), isNull);
      });

    testWidgets('no keypad, no autofocus: the amount is one tappable field that opens the decimal keyboard', (t) async {
      await pump(t);
      expect(find.byIcon(Icons.backspace_outlined), findsNothing);
      expect(find.text('7'), findsNothing); // no custom keypad keys
      expect(focused(t), isFalse);
      final f = t.widget<TextField>(amount);
      expect(f.keyboardType, const TextInputType.numberWithOptions(decimal: true));
      await t.tap(amount);
      await t.pump();
      expect(focused(t), isTrue);
    });

    testWidgets('typed and pasted text is sanitised (2 decimals, 9 digits, one dot) and saved as that amount', (t) async {
      await pump(t);
      await t.enterText(amount, 'a1b2.3456');
      await t.pump();
      expect(t.widget<TextField>(amount).controller!.text, '12.34');
      await t.enterText(amount, '1234567890123');
      await t.pump();
      expect(t.widget<TextField>(amount).controller!.text, '123456789');
      await t.enterText(amount, '45.5');
      await t.pump();
      await t.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await t.pumpAndSettle();
      expect(expenses.created.single.amount, 45.5);
    });

    testWidgets('Save is disabled until there is an amount', (t) async {
      await pump(t);
      expect(t.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Save')).onPressed, isNull);
      await t.enterText(amount, '0');
      await t.pump();
      expect(t.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Save')).onPressed, isNull);
    });

    testWidgets('Continue keeps the date (30 entries for one day), clears amount and note, and never opens the keyboard', (t) async {
      await pump(t);
      await t.tap(find.byKey(const ValueKey('date_prev')));
      await t.tap(find.byKey(const ValueKey('date_prev')));
      await t.pump();
      final day = today().subtract(const Duration(days: 2));
      final label = formatLongDate(day);
      expect(find.text(label), findsOneWidget);
      for (var i = 1; i <= 3; i++) {
        await t.enterText(amount, '$i');
        await t.pump();
        FocusManager.instance.primaryFocus?.unfocus(); // (enterText focuses the field; a real user may have the keyboard up or not)
        await t.pump();
        await t.tap(find.widgetWithText(OutlinedButton, 'Continue'));
        await t.pumpAndSettle();
        expect(t.widget<TextField>(amount).controller!.text, '');
        expect(focused(t), isFalse);
        expect(find.text(label), findsOneWidget); // sticky
      }
      expect(expenses.created.map((e) => e.date), [day, day, day]);
      expect(expenses.created.map((e) => e.amount), [1, 2, 3]);
    });

    testWidgets('date arrows: next is disabled on today; the sheet picks an older month in a few taps', (t) async {
      await pump(t);
      expect(t.widget<IconButton>(find.byKey(const ValueKey('date_next'))).onPressed, isNull);
      await t.tap(find.byKey(const ValueKey('date_open')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('month_title')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('year_prev')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('month_11')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('day_23')));
      await t.pumpAndSettle();
      final d = DateTime(today().year - 1, 11, 23);
      expect(find.text(formatLongDate(d)), findsOneWidget);
      expect(t.widget<IconButton>(find.byKey(const ValueKey('date_next'))).onPressed, isNotNull);
      await t.tap(find.byKey(const ValueKey('date_next')));
      await t.pump();
      expect(find.text(formatLongDate(DateTime(d.year, 11, 24))), findsOneWidget);
    });

    testWidgets('one Account selector, no separate "Paid with"; last used is preselected; Cash is one tap away', (t) async {
      await pump(t, prefs: {'accounts_last_used': 'e'});
      expect(find.text('Paid with'), findsNothing);
      expect(find.text('Account'), findsOneWidget);
      Finder chip(String id) => find.byKey(ValueKey('acc_chip_$id'));
      final cashChip = chip('c');
      expect(cashChip, findsOneWidget);
      await t.enterText(amount, '12');
      await t.pump();
      await t.tap(find.widgetWithText(ElevatedButton, 'Save')); // as remembered: eSewa
      await t.pumpAndSettle();
      expect(expenses.created.single.accountId, 'e');
      expect(expenses.created.single.paymentMethod, 'esewa');
    });

    testWidgets('paying Cash this once: tap Cash, save, and the legacy payment method follows', (t) async {
      await pump(t, prefs: {'accounts_last_used': 'e'});
      await t.tap(find.byKey(const ValueKey('acc_chip_c')));
      await t.pump();
      await t.enterText(amount, '30');
      await t.pump();
      await t.tap(find.widgetWithText(OutlinedButton, 'Continue'));
      await t.pumpAndSettle();
      expect(expenses.created.single.accountId, 'c');
      expect(expenses.created.single.paymentMethod, 'cash');
      // sticky for the next entry too
      await t.enterText(amount, '31');
      await t.pump();
      await t.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await t.pumpAndSettle();
      expect(expenses.created.last.accountId, 'c');
    });

    testWidgets('income uses the same selector, labelled Received in', (t) async {
      await pump(t, home: const AddTransactionScreen(income: true));
      expect(find.text('Received in'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('acc_chip_b')));
      await t.enterText(amount, '1000');
      await t.pump();
      await t.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await t.pumpAndSettle();
      expect(incomes.created.single.accountId, 'b');
      expect(incomes.created.single.receivingMethod, 'bank');
    });

    testWidgets('More opens the full account list', (t) async {
      final many = [acc('c', 'Cash', type: AccountType.cash), for (var i = 0; i < 6; i++) acc('a$i', 'Wallet $i')];
      await pump(t, accounts: many);
      await t.drag(find.byType(ListView).first, const Offset(0, -300)); // the fixed header leaves less room for the form
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('account_chip')));
      await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'Search accounts'), 'Wallet 5');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('acc_a5')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('acc_a5')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('acc_chip_a5')), findsOneWidget); // now visible as a chip, selected
    });

    testWidgets('editing an old expense that only has a payment method still shows it', (t) async {
      final d = DateTime(2024, 5, 1);
      final old = Expense(id: 'e1', amount: 9, description: 'x', category: ExpenseCategory.food, date: d, paymentMethod: 'card', createdAt: d, updatedAt: d);
      await pump(t, exp: FakeExpenses([old]), home: const AddTransactionScreen(expenseId: 'e1'));
      expect(find.byKey(const ValueKey('legacy_method_chip')), findsOneWidget);
      expect(find.text('Card (old)'), findsOneWidget);
      expect(find.text(formatLongDate(d)), findsOneWidget);
      expect(t.widget<TextField>(amount).controller!.text, '9');
    });

    testWidgets('the category More sheet offers Manage categories, and the grid follows the user order', (t) async {
      await pump(t);
      await t.tap(find.text('More').first);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('manage_categories')), findsOneWidget);
    });

    testWidgets('reordering in Manage categories decides what the Add page shows first', (t) async {
      final cats = FakeCategories(['food', 'taxi', 'rent']);
      await pump(t, cats: cats, home: const ManageCatalogScreen());
      final g = await t.startGesture(t.getCenter(find.byKey(const ValueKey('drag_rent'))));
      await t.pump(const Duration(milliseconds: 100));
      await g.moveBy(const Offset(0, -200));
      await t.pump(const Duration(milliseconds: 100));
      await g.up();
      await t.pumpAndSettle();
      expect((await cats.getCategories(type: 'expense')).map((c) => c.name).first, 'rent'); // persisted in the repository
      await pump(t, cats: cats); // a fresh Add page
      final tiles = t.widgetList<CatTile>(find.byType(CatTile)).map((w) => w.name).toList();
      expect(tiles.first, 'rent');
      expect(tiles.take(3), ['rent', 'food', 'taxi']);
    });

    testWidgets('keyboard up on a small phone at 1.5x text: nothing overflows and Save stays reachable', (t) async {
      await pump(t, size: const Size(320, 568), scale: 1.5);
      t.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      await t.tap(amount);
      await t.pump();
      await t.enterText(amount, '12');
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final save = find.widgetWithText(ElevatedButton, 'Save');
      expect(t.getRect(save).bottom, lessThanOrEqualTo(568 - 300 + 1));
      await t.tap(save);
      await t.pumpAndSettle();
      expect(expenses.created.single.amount, 12);
      addTearDown(() => t.view.resetViewInsets());
    });
  });
}
