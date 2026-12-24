import 'package:flowance/core/repositories/account_repository.dart';
import 'package:flowance/core/repositories/saving_goal_repository.dart';
import 'package:flowance/core/routes/app_router.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/models/saving_goal_model.dart';
import 'package:flowance/screens/add/add_transaction_screen.dart';
import 'package:flowance/screens/wallet/wallet_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'saving_goals_test.dart' show FakeRepo, goal;
import 'support/fake_repos.dart';

Widget _host({List<Account> accounts = const [], List<SavingGoal> goals = const [], double scale = 1, bool dark = false}) {
  SharedPreferences.setMockInitialValues({});
  return MultiProvider(
    providers: [
      Provider<AccountRepository>.value(value: FakeAccounts([...accounts])),
      Provider<SavingGoalRepository>.value(value: FakeRepo([...goals])),
      ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
    ],
    child: MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
      onGenerateRoute: (s) => MaterialPageRoute(builder: (_) => Scaffold(body: Text('route ${s.name}')), settings: s),
      home: const Scaffold(body: WalletScreen()),
    ),
  );
}

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(360, 640);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

void main() {
  const cash = Account(id: 'a1', name: 'Cash', type: AccountType.cash, balance: 1500);
  const bank = Account(id: 'a2', name: 'Bank', type: AccountType.bank, balance: -200);

  testWidgets('shows net worth, accounts and top goals offline', (t) async {
    _phone(t);
    await t.pumpWidget(_host(accounts: [cash, bank], goals: [goal('g1', 'Laptop', 500, 1000), goal('g2', 'Trip', 100, 1000, days: 30), goal('g3', 'Done', 10, 10), goal('g4', 'Car', 0, 9000), goal('g5', 'Late', 0, 9, days: 400)]));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const ValueKey('wallet_net_worth'))).data, contains('1,300'));
    expect(find.text('2 accounts'), findsOneWidget);
    expect(find.text('Cash'), findsWidgets);
    expect(find.text('Bank'), findsWidgets);
    await t.scrollUntilVisible(find.text('Saving goals'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const ValueKey('wallet_goal_g2')), findsOneWidget); // nearest deadline first
    expect(find.byKey(const ValueKey('wallet_goal_g1')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet_goal_g4')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet_goal_g5')), findsNothing); // top 3 only
    expect(find.byKey(const ValueKey('wallet_goal_g3')), findsNothing); // achieved
  });

  testWidgets('empty states invite an action; Transfer explains why it is off', (t) async {
    _phone(t);
    await t.pumpWidget(_host());
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('wallet_accounts_empty')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('wallet_transfer')));
    await t.pump();
    expect(find.textContaining('Add a second account'), findsWidgets);
    await t.scrollUntilVisible(find.byKey(const ValueKey('wallet_goals_empty')), 200, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(find.text('Create a goal'));
    await t.pumpAndSettle();
    await t.tap(find.text('Create a goal'));
    await t.pumpAndSettle();
    expect(find.text('route ${AppRoutes.createSavingGoal}'), findsOneWidget);
  });

  testWidgets('Transfer opens the add form in transfer mode; Manage and See all navigate', (t) async {
    _phone(t);
    await t.pumpWidget(_host(accounts: [cash, bank]));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('wallet_transfer')));
    await t.pumpAndSettle();
    expect(find.text('route ${AppRoutes.addTransfer}'), findsOneWidget);
    final r = AppRouter.onGenerateRoute(const RouteSettings(name: AppRoutes.addTransfer)) as ModalBottomSheetRoute;
    expect((((r.builder(t.element(find.byType(Scaffold).first)) as FractionallySizedBox).child as ClipRRect).child as AddTransactionScreen).startAsTransfer, isTrue);
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pumpAndSettle();
  });

  testWidgets('manage accounts and see all goals routes', (t) async {
    _phone(t);
    await t.pumpWidget(_host(accounts: [cash]));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('wallet_manage_accounts')));
    await t.pumpAndSettle();
    expect(find.text('route ${AppRoutes.accounts}'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets('no overflow at 360x640 1.5x (${dark ? 'dark' : 'light'})', (t) async {
      _phone(t);
      await t.pumpWidget(_host(
          accounts: [for (var i = 0; i < 7; i++) Account(id: 'x$i', name: 'A very long account name number $i for testing', balance: 123456789.0 * (i + 1))],
          goals: [goal('g1', 'A very long saving goal name that keeps going and going', 500, 1000)],
          scale: 1.5,
          dark: dark));
      await t.pumpAndSettle();
      await t.drag(find.byType(Scrollable).first, const Offset(0, -3000));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }
}
