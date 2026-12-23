import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flowance/core/repositories/expense_repository.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/screens/add/add_transaction_screen.dart';
import 'package:flowance/widgets/activity_widgets.dart';

Account acc(String id, String name, {double bal = 0, bool archived = false}) =>
    Account(id: id, name: name, balance: bal, archived: archived);

class _Repo implements ExpenseRepository {
  @override
  Future<List<Expense>> getExpenses({ExpenseCategory? category, DateTime? startDate, DateTime? endDate, double? minAmount, double? maxAmount, String? searchTerm}) async => [];
  @override
  Future<bool> deleteExpense(String id) async => true;
  @override
  Future<Expense?> createExpense(Expense e) async => e;
  @override
  Future<Expense?> getExpenseById(String id) async => null;
  @override
  Future<Expense?> updateExpense(Expense e) async => e;
}

class _Api extends FinanceApi {
  final List<Map<String, dynamic>> accts;
  Map<String, dynamic>? created;
  _Api(this.accts) : super(ApiClient(AuthService()));
  @override
  Future<List<Map<String, dynamic>>> accounts() async => [for (final a in accts) a];
  @override
  Future<List<Map<String, dynamic>>> categories({String? type}) async => [];
  @override
  Future<List<Map<String, dynamic>>> paymentMethods() async => [];
  @override
  Future<List<Map<String, dynamic>>> incomes() async => [];
  @override
  Future<Map<String, dynamic>> createTransfer({required String fromAccountId, required String toAccountId, required double amount, required DateTime date, String? note}) async =>
      created = {'from': fromAccountId, 'to': toAccountId, 'amount': amount};
}

Widget host(FinanceApi api) => MultiProvider(
      providers: [
        Provider<ExpenseRepository>.value(value: _Repo()),
        Provider<FinanceApi>.value(value: api),
        ChangeNotifierProvider(create: (_) => PreferencesService(api)),
      ],
      child: const MaterialApp(home: AddTransactionScreen()),
    );

Map<String, dynamic> j(String id, String name, double bal) => {'id': id, 'name': name, 'type': 'cash', 'openingBalance': 0, 'balance': bal, 'archived': false};

void main() {
  group('account logic', () {
    final a = acc('1', 'Cash'), b = acc('2', 'Bank'), old = acc('3', 'Old', archived: true);

    test('default account: last used, else the only one, else none', () {
      expect(defaultAccount([a, b], '2')?.id, '2');
      expect(defaultAccount([a], null)?.id, '1');
      expect(defaultAccount([a, b], null), isNull);
      expect(defaultAccount([a, b], '9'), isNull);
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
      await t.pumpWidget(host(_Api([])));
      await t.pumpAndSettle();
      await t.tap(find.text('Transfer'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer_prompt')), findsOneWidget);
      await t.tap(find.text('5'));
      await t.pump();
      expect(t.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Save')).onPressed, isNull);
    });

    testWidgets('swap, warning when over balance, and save', (t) async {
      final api = _Api([j('1', 'Cash', 100), j('2', 'Bank', 5000)]);
      await t.pumpWidget(host(api));
      await t.pumpAndSettle();
      await t.tap(find.text('Transfer'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('transfer_swap'))); // From = Bank
      await t.pump();
      await t.tap(find.byKey(const ValueKey('transfer_swap'))); // back: From = Cash (100)
      await t.pump();
      for (final k in ['5', '0', '0']) {
        await t.tap(find.text(k).first);
      }
      await t.pump();
      expect(find.byKey(const ValueKey('transfer_warn')), findsOneWidget);
      final save = find.widgetWithText(ElevatedButton, 'Save');
      expect(t.widget<ElevatedButton>(save).onPressed, isNotNull); // warns, does not block
      await t.tap(save);
      await t.pumpAndSettle();
      expect(api.created, {'from': '1', 'to': '2', 'amount': 500.0});
    });
  });
}
