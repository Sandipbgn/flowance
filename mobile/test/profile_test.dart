import 'dart:convert';
import 'dart:io';
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/repositories/account_repository.dart';
import 'package:flowance/core/repositories/budget_repository.dart';
import 'package:flowance/core/repositories/catalog_repository.dart';
import 'package:flowance/core/repositories/expense_repository.dart';
import 'package:flowance/core/repositories/income_repository.dart';
import 'package:flowance/core/repositories/transfer_repository.dart';
import 'package:flowance/core/local/local_attachment_repository.dart';
import 'package:flowance/core/routes/app_router.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/app_lock_service.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/core/services/secure_http.dart';
import 'package:flowance/core/sync/sync_engine.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/models/budget_model.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/screens/dashboard/dashboard_screen.dart';
import 'package:flowance/screens/profile/my_profile_screen.dart';
import 'package:flowance/screens/profile/profile_header.dart';
import 'package:flowance/screens/profile/profile_stats.dart';
import 'package:flowance/screens/profile/signed_in_devices_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_repos.dart';
import 'support/fake_sync_server.dart';

class _Budgets implements BudgetRepository {
  @override
  Future<List<Budget>> getBudgets({ExpenseCategory? category, int? month, int? year}) async => [];
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError();
}

class _FailingExpenses extends FakeExpenses {
  @override
  Future<List<Expense>> getExpenses({ExpenseCategory? category, DateTime? startDate, DateTime? endDate, double? minAmount, double? maxAmount, String? searchTerm}) async =>
      throw Exception('db');
}

class FakeSessionsApi extends FinanceApi {
  FakeSessionsApi() : super(ApiClient(AuthService()));
  List<Json> items = [
    {'id': 'me', 'ip': '10.0.0.1', 'userAgent': 'Dart/3.5 (dart:io)', 'lastUsedAt': DateTime.now().toIso8601String(), 'current': true},
    {'id': 'old', 'ip': '203.0.113.9', 'userAgent': 'Mozilla/5.0 (Linux; Android 14)', 'lastUsedAt': DateTime.now().subtract(const Duration(days: 3)).toIso8601String(), 'current': false},
  ];
  Object? failWith;
  final revoked = <String>[];
  var loggedOutAll = false;
  @override
  Future<List<Json>> sessions() async => failWith != null ? throw failWith! : items;
  @override
  Future<void> revokeSession(String id) async {
    if (failWith != null) throw failWith!;
    revoked.add(id);
  }

  @override
  Future<void> logoutAll() async {
    if (failWith != null) throw failWith!;
    loggedOutAll = true;
  }
}

final _userJson = jsonEncode({
  'id': 'u1',
  'email': 'sandip.a.very.long.email.address@example-company.com',
  'firstName': 'Sandip',
  'lastName': 'Bajagain',
  'phone': '+977 9800000000',
  'isEmailVerified': true,
  'createdAt': '2025-03-04T00:00:00Z',
});

/// Signed in, network down.
Future<AuthService> _auth() async {
  FlutterSecureStorage.setMockInitialValues({'token': 't', 'refreshToken': 'r', 'user': _userJson});
  final a = AuthService(http: SecureHttp(client: MockClient((_) async => throw const SocketException('offline')), baseUrl: 'https://api.test'));
  await a.ready;
  return a;
}

SyncEngine _engine() => SyncEngine(db: DBProvider(), transport: FakeSyncServer(), isAuthenticated: () => true, observeLifecycle: false);

Future<Widget> _app(Widget home,
    {FakeExpenses? expenses, FakeAccounts? accounts, FinanceApi? api, double scale = 1, RouteFactory? routes, FakeAttachmentRepo? attachments}) async {
  SharedPreferences.setMockInitialValues({});
  final auth = await _auth();
  return MultiProvider(
    providers: [
      Provider<SyncEngine>.value(value: _engine()),
      Provider<ExpenseRepository>.value(value: expenses ?? FakeExpenses()),
      Provider<IncomeRepository>.value(value: FakeIncomes()),
      Provider<TransferRepository>.value(value: FakeTransfers()),
      Provider<AccountRepository>.value(value: accounts ?? FakeAccounts()),
      Provider<CategoryRepository>.value(value: FakeCategories()),
      Provider<PaymentMethodRepository>.value(value: FakePayments()),
      Provider<LocalAttachmentRepository>.value(value: attachments ?? FakeAttachmentRepo()),
      Provider<BudgetRepository>.value(value: _Budgets()),
      Provider<FinanceApi>.value(value: api ?? FakeSessionsApi()),
      ChangeNotifierProvider<AuthService>.value(value: auth),
      ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
      ChangeNotifierProvider(create: (_) => AppLockService(supportCheck: () async => true)),
    ],
    child: MaterialApp(
      onGenerateRoute: routes ?? (s) => MaterialPageRoute(builder: (_) => Scaffold(body: Text('route ${s.name}')), settings: s),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: home,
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
  group('loggingStreak', () {
    final today = DateTime(2026, 12, 24);
    DateTime d(int back) => DateTime(2026, 12, 24 - back);
    test('empty and single day', () {
      expect(loggingStreak([], today), 0);
      expect(loggingStreak([d(0)], today), 1);
    });
    test('counts consecutive days, duplicates once', () {
      expect(loggingStreak([d(0), d(0), d(1), d(2)], today), 3);
    });
    test('nothing today yet: streak ending yesterday still counts', () {
      expect(loggingStreak([d(1), d(2)], today), 2);
    });
    test('a gap ends the streak; two days ago only is 0', () {
      expect(loggingStreak([d(0), d(1), d(3)], today), 2);
      expect(loggingStreak([d(2)], today), 0);
    });
    test('future dates are ignored and the streak crosses month and year ends', () {
      expect(loggingStreak([DateTime(2026, 12, 25), DateTime(2026, 12, 30)], today), 0);
      expect(loggingStreak([DateTime(2026, 1, 1), DateTime(2025, 12, 31), DateTime(2025, 12, 30)], DateTime(2026, 1, 1)), 3);
    });
    test('times of day do not matter', () {
      expect(loggingStreak([DateTime(2026, 12, 24, 23, 59), DateTime(2026, 12, 23, 0, 1)], today), 2);
    });
  });

  test('lastDaysLogged: 7 flags oldest first, today last; future and old dates ignored', () {
    final today = DateTime(2026, 12, 24);
    final w = lastDaysLogged([DateTime(2026, 12, 24, 9), DateTime(2026, 12, 22), DateTime(2026, 12, 18), DateTime(2026, 12, 17), DateTime(2026, 12, 25)], today);
    expect(w, [true, false, false, false, true, false, true]);
    expect(lastDaysLogged([], today), List.filled(7, false));
    expect(lastDaysLogged([DateTime(2026, 1, 1)], DateTime(2026, 1, 2)).last, false); // crosses year end without throwing
    expect(lastDaysLogged([DateTime(2025, 12, 31)], DateTime(2026, 1, 2))[4], true);
  });

  test('ProfileStats: a failing query gives null for that field only', () async {
    final s = await ProfileStats.load(_FailingExpenses(), FakeIncomes(), FakeAccounts([const Account(id: 'a', name: 'Cash'), const Account(id: 'b', name: 'Old', archived: true)]),
        FakeAttachmentRepo()..total = 4);
    expect(s.transactions, isNull);
    expect(s.streak, isNull);
    expect(s.accounts, 1);
    expect(s.bills, 4);
  });

  test('friendlyDay and deviceLabel', () {
    final now = DateTime(2026, 12, 24, 10);
    String f(DateTime x) => friendlyDay(x, now, (d) => 'FULL${d.year}');
    expect(f(DateTime(2026, 12, 24)), 'Today');
    expect(f(DateTime(2026, 12, 23, 23, 59)), 'Yesterday');
    expect(f(DateTime(2026, 11, 12)), '12 Nov');
    expect(f(DateTime(2025, 11, 12)), 'FULL2025');
    expect(deviceLabel('Dart/3.5 (dart:io)'), 'Flowance app');
    expect(deviceLabel('Mozilla/5.0 (Linux; Android 14)'), 'Android phone');
    expect(deviceLabel(null), 'Unknown device');
  });

  group('my profile', () {
    testWidgets('renders offline from local data, no overflow at 1.5x text on 360x640', (t) async {
      _phone(t);
      final sem = t.ensureSemantics();
      final now = DateTime.now();
      final expenses = FakeExpenses([
        for (var i = 0; i < 3; i++)
          Expense(id: 'e$i', amount: 10, description: 'x', category: ExpenseCategory.food, date: DateTime(now.year, now.month, now.day - i), createdAt: now, updatedAt: now),
      ]);
      await t.pumpWidget(await _app(const MyProfileScreen(),
          expenses: expenses, accounts: FakeAccounts([const Account(id: 'a', name: 'Cash')]), attachments: FakeAttachmentRepo()..total = 2, scale: 1.5));
      await t.pumpAndSettle();
      expect(find.text('Sandip Bajagain'), findsWidgets);
      expect(find.text('SB'), findsWidgets);
      expect(find.text('Member since Mar 2025'), findsOneWidget);
      expect(find.byTooltip('Edit profile'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Logged on 3 of the last 7 days')), findsOneWidget);
      expect(find.text('3 of 7 days logged this week'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('stat_tx'))).data, '3');
      expect(t.widget<Text>(find.byKey(const ValueKey('stat_streak'))).data, '3');
      expect(t.widget<Text>(find.byKey(const ValueKey('stat_acc'))).data, '1');
      expect(t.widget<Text>(find.byKey(const ValueKey('stat_bills'))).data, '2');
      for (final label in ['Display currency', 'Change password', 'App lock', 'Signed-in devices', 'Export my data', 'Delete account and data', 'Sign out']) {
        await t.scrollUntilVisible(find.text(label), 200, scrollable: find.byType(Scrollable).first);
        expect(find.text(label), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      sem.dispose();
    });

    for (final dark in [false, true]) {
      testWidgets('collapses on scroll without errors, no overflow at 360x640 1.5x (${dark ? 'dark' : 'light'})', (t) async {
        _phone(t);
        final app = await _app(const MyProfileScreen(), scale: 1.5);
        await t.pumpWidget(Theme(data: dark ? ThemeData.dark() : ThemeData.light(), child: app));
        await t.pumpAndSettle();
        await t.drag(find.byType(CustomScrollView), const Offset(0, -140));
        await t.pump();
        await t.drag(find.byType(CustomScrollView), const Offset(0, -2000));
        await t.pumpAndSettle();
        expect(find.byTooltip('Back'), findsOneWidget);
        expect(find.byTooltip('Edit profile'), findsOneWidget);
        await t.drag(find.byType(CustomScrollView), const Offset(0, 3000));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('ring skips its animation with reduced motion and is announced', (t) async {
      final app = await _app(const MyProfileScreen());
      await t.pumpWidget(MediaQuery(data: const MediaQueryData(disableAnimations: true), child: app));
      await t.pump();
      await t.pump();
      final painter = (t.widgetList<CustomPaint>(find.descendant(of: find.byType(WeekRing), matching: find.byType(CustomPaint))).first.painter as WeekRingPainter);
      expect(painter.progress, 1);
      await t.pumpAndSettle();
    });

    test('WeekRingPainter repaints on change', () {
      const a = WeekRingPainter(days: [true, false, false, false, false, false, true]);
      expect(a.shouldRepaint(const WeekRingPainter(days: [true, false, false, false, false, false, true], progress: 0.5)), isTrue);
      expect(a.shouldRepaint(const WeekRingPainter(days: [true, false, false, false, false, false, true])), isFalse);
    });

    testWidgets('Signed-in devices row opens the devices route; back button present', (t) async {
      await t.pumpWidget(await _app(const MyProfileScreen()));
      await t.pumpAndSettle();
      expect(find.byTooltip('Back'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Signed-in devices'), 200, scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      await t.tap(find.text('Signed-in devices'));
      await t.pumpAndSettle();
      expect(find.text('route ${AppRoutes.devices}'), findsOneWidget);
    });

    testWidgets('App section: preferences rows navigate, appearance switches theme, about opens', (t) async {
      _phone(t);
      await t.pumpWidget(await _app(const MyProfileScreen()));
      await t.pumpAndSettle();
      Future<void> open(String label, String route) async {
        await t.scrollUntilVisible(find.text(label), 200, scrollable: find.byType(Scrollable).first);
        await t.drag(find.byType(Scrollable).first, const Offset(0, 150)); // clear of the pinned header
        await t.pumpAndSettle();
        await t.tap(find.text(label));
        await t.pumpAndSettle();
        expect(find.text('route $route'), findsOneWidget, reason: label);
        t.state<NavigatorState>(find.byType(Navigator)).pop();
        await t.pumpAndSettle();
      }
      await open('Preferences', AppRoutes.preferences);
      await open('Categories', AppRoutes.manageCatalog);
      await open('Notifications', AppRoutes.notifications);
      await open('Sync', AppRoutes.syncStatus);
      await t.scrollUntilVisible(find.text('Dark'), 200, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text('Dark'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('About Flowance'), 200, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text('About Flowance'));
      await t.pumpAndSettle();
      expect(find.byType(AboutDialog), findsOneWidget);
    });
  });

  group('home', () {
    testWidgets('avatar opens the profile and is a 48px target', (t) async {
      await t.pumpWidget(await _app(const Scaffold(body: DashboardScreen())));
      await t.pumpAndSettle();
      expect(t.getSize(find.byKey(const ValueKey('home_avatar'))), const Size(48, 48));
      await t.tap(find.byKey(const ValueKey('home_avatar')));
      await t.pumpAndSettle();
      expect(find.text('route ${AppRoutes.me}'), findsOneWidget);
    });

    testWidgets('Latest: no raw ISO date, no repeated category, shows account; no overflow at 1.5x', (t) async {
      _phone(t);
      final now = DateTime.now();
      final y = now.subtract(const Duration(days: 1));
      Expense e(String id, String desc, DateTime d, String? acc) =>
          Expense(id: id, amount: 50, description: desc, category: ExpenseCategory.food, date: d, createdAt: d, updatedAt: d, accountId: acc);
      final expenses = FakeExpenses([
        e('a', 'Food', now, 'a1'),
        e('b', 'A very long lunch description with the team near the office downtown', DateTime(y.year, y.month, y.day), 'a1'),
      ]);
      await t.pumpWidget(await _app(const Scaffold(body: DashboardScreen()), expenses: expenses, accounts: FakeAccounts([const Account(id: 'a1', name: 'eSewa wallet')]), scale: 1.5));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('Latest'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Food · Today · eSewa wallet'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Text && w.data == 'Food' && w.style?.fontSize == 14.5), findsOneWidget); // row title, once
      expect(find.textContaining('Food · Yesterday'), findsOneWidget);
      expect(find.textContaining(RegExp(r'\d{4}-\d{2}-\d{2}')), findsNothing);
      expect(t.takeException(), isNull);
    });
  });

  group('signed-in devices', () {
    Future<FakeSessionsApi> open(WidgetTester t, {double scale = 1, FakeSessionsApi? api}) async {
      final a = api ?? FakeSessionsApi();
      await t.pumpWidget(await _app(const SignedInDevicesScreen(), api: a, scale: scale));
      await t.pumpAndSettle();
      return a;
    }

    testWidgets('lists devices, flags this one, only others can be revoked', (t) async {
      _phone(t);
      await open(t, scale: 1.5);
      expect(find.text('This device'), findsOneWidget);
      expect(find.text('Flowance app'), findsOneWidget);
      expect(find.text('Android phone'), findsOneWidget);
      expect(find.byTooltip('Sign out this device'), findsOneWidget);
      expect(find.text('IP 203.0.113.9'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('revoke asks to confirm, then removes the row', (t) async {
      final api = await open(t);
      await t.tap(find.byTooltip('Sign out this device'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(api.revoked, isEmpty);
      await t.tap(find.byTooltip('Sign out this device'));
      await t.pumpAndSettle();
      await t.tap(find.text('Sign out device'));
      await t.pumpAndSettle();
      expect(api.revoked, ['old']);
      expect(find.byKey(const ValueKey('device_old')), findsNothing);
      expect(find.byKey(const ValueKey('device_me')), findsOneWidget);
    });

    testWidgets('offline shows a friendly message and retry works', (t) async {
      final api = FakeSessionsApi()..failWith = Exception('offline');
      await open(t, api: api);
      expect(find.textContaining('You are offline'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      api.failWith = null;
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.text('This device'), findsOneWidget);
    });

    testWidgets('server error shows its message', (t) async {
      await open(t, api: FakeSessionsApi()..failWith = ApiException(500, 'Server is busy'));
      expect(find.text('Server is busy'), findsOneWidget);
    });

    testWidgets('empty list invites a retry', (t) async {
      await open(t, api: FakeSessionsApi()..items = []);
      expect(find.text('No active devices found.'), findsOneWidget);
    });

    testWidgets('offline revoke keeps the row and says why', (t) async {
      final api = await open(t);
      api.failWith = Exception('offline');
      await t.tap(find.byTooltip('Sign out this device'));
      await t.pumpAndSettle();
      await t.tap(find.text('Sign out device'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('device_old')), findsOneWidget);
      expect(find.textContaining('You are offline'), findsOneWidget);
    });
  });
}
