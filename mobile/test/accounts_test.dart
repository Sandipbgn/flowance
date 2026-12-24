import 'package:flowance/core/local/local_attachment_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
import 'package:flowance/screens/add/add_transaction_screen.dart';
import 'package:flowance/widgets/activity_widgets.dart';
import 'support/fake_repos.dart';

Account acc(String id, String name, {double bal = 0, bool archived = false}) =>
    Account(id: id, name: name, balance: bal, archived: archived);

Widget host(FakeAccounts accounts, FakeTransfers transfers) => MultiProvider(
      providers: [
        Provider<ExpenseRepository>.value(value: FakeExpenses()),
        Provider<IncomeRepository>.value(value: FakeIncomes()),
        Provider<TransferRepository>.value(value: transfers),
        Provider<AccountRepository>.value(value: accounts),
        Provider<CategoryRepository>.value(value: FakeCategories()),
        Provider<PaymentMethodRepository>.value(value: FakePayments()),
        Provider<LocalAttachmentRepository>.value(value: FakeAttachmentRepo()),
        ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
      ],
      child: const MaterialApp(home: AddTransactionScreen()),
    );


void main() {
  group('account logic', () {
    final a = acc('1', 'Cash'), b = acc('2', 'Bank'), old = acc('3', 'Old', archived: true);

    test('default account: last used, else the only one, else none', () {
      expect(defaultAccount([a, b], '2')?.id, '2');
      expect(defaultAccount([a], null)?.id, '1');
      expect(defaultAccount([a, b], null)?.id, '1'); // Cash is the fallback
      expect(defaultAccount([b, acc('4', 'eSewa')], null), isNull);
      expect(defaultAccount([a, b], '9')?.id, '1');
      expect(defaultAccount([a, old], '3')?.id, '1'); // archived last-used is ignored, one active left
      expect(defaultAccount(const [], null), isNull);
    });

    test('transfer defaults pick two different active accounts', () {
      expect(transferDefaults([a, b, old], '2'), ('2', '1'));
      expect(transferDefaults([a], null), ('1', null));
      expect(transferDefaults(const [], null), (null, null));
    });

    test('swap and validation', () {
      expect(swapAccounts('1', '2'), ('2', '1'));
      expect(validateTransfer(fromId: '1', toId: '1', amount: 5), isNotNull);
      expect(validateTransfer(fromId: null, toId: '1', amount: 5), isNotNull);
      expect(validateTransfer(fromId: '1', toId: '2', amount: 0), isNotNull);
      expect(validateTransfer(fromId: '1', toId: '2', amount: double.nan), isNotNull);
      expect(validateTransfer(fromId: '1', toId: '2', amount: 5), isNull);
    });

    test('warning when amount exceeds source balance', () {
      expect(exceedsBalance(acc('1', 'Cash', bal: 100), 100.01), isTrue);
      expect(exceedsBalance(acc('1', 'Cash', bal: 100), 100), isFalse);
      expect(exceedsBalance(null, 5), isFalse);
    });

    test('name and opening balance validation', () {
      expect(validateAccountName(' cash ', [a]), isNotNull);
      expect(validateAccountName('cash', [a], exceptId: '1'), isNull);
      expect(validateAccountName('', [a]), isNotNull);
      expect(validateAccountName('x' * 41, [a]), isNotNull);
      expect(parseOpeningBalance(''), 0);
      expect(parseOpeningBalance('1,200.456'), 1200.46);
      expect(parseOpeningBalance('-1'), isNull);
      expect(parseOpeningBalance('abc'), isNull);
    });

    test('net worth ignores archived accounts', () {
      expect(netWorth([acc('1', 'A', bal: 10), acc('2', 'B', bal: -3), acc('3', 'C', bal: 99, archived: true)]), 7);
    });

    test('transfers are never summed as income or expense and filter by type/account', () {
      final d = DateTime(2025, 1, 5);
      final txs = [
        Tx('1', false, 50, 'Lunch', 'food', null, d, null),
        Tx('2', true, 200, 'Pay', 'salary', null, d, null, accountId: 'a'),
        Tx('3', false, 1000, '', 'transfer', null, d, null, transfer: true, accountId: 'a', toAccountId: 'b'),
      ];
      final s = summarize(txs);
      expect((s.income, s.expense), (200.0, 50.0));
      expect(applyFilter(txs, const ActivityFilter(type: 'transfer')).map((t) => t.id), ['3']);
      expect(applyFilter(txs, const ActivityFilter(type: 'expense')).map((t) => t.id), ['1']);
      expect(applyFilter(txs, const ActivityFilter(accounts: {'b'})).map((t) => t.id), ['3']);
      expect(applyFilter(txs, const ActivityFilter(accounts: {'a'})).map((t) => t.id).toSet(), {'2', '3'});
    });
  });

  group('Transfer mode', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    });

    testWidgets('with no accounts, shows a prompt and cannot save', (t) async {
      await t.pumpWidget(host(FakeAccounts(), FakeTransfers()));
      await t.pumpAndSettle();
      await t.tap(find.text('Transfer'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer_prompt')), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('amount_field')), '5');
      await t.pump();
      expect(t.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Save')).onPressed, isNull);
    });

    testWidgets('swap, warning when over balance, and save', (t) async {
      final transfers = FakeTransfers();
      await t.pumpWidget(host(FakeAccounts([acc('1', 'Cash', bal: 100), acc('2', 'Bank', bal: 5000)]), transfers));
      await t.pumpAndSettle();
      await t.tap(find.text('Transfer'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('transfer_swap'))); // From = Bank
      await t.pump();
      await t.tap(find.byKey(const ValueKey('transfer_swap'))); // back: From = Cash (100)
      await t.pump();
      await t.enterText(find.byKey(const ValueKey('amount_field')), '500');
      await t.pump();
      expect(find.byKey(const ValueKey('transfer_warn')), findsOneWidget);
      final save = find.widgetWithText(ElevatedButton, 'Save');
      expect(t.widget<ElevatedButton>(save).onPressed, isNotNull); // warns, does not block
      await t.tap(save);
      await t.pumpAndSettle();
      expect(transfers.items.map((x) => (x.fromAccountId, x.toAccountId, x.amount)), [('1', '2', 500.0)]);
    });
  });
}
