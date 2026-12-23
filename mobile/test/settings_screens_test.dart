import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/export_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/core/repositories/expense_repository.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/screens/catalog/manage_catalog_screen.dart';
import 'package:flowance/screens/notifications/notifications_screen.dart';
import 'package:flowance/screens/auth/register_screen.dart';

class FakeApi extends FinanceApi {
  FakeApi() : super(ApiClient(AuthService()));
  List<Json> notes = [];
  @override
  Future<List<Json>> categories({String? type}) async => type == 'income'
      ? [{'id': 'i1', 'name': 'salary', 'userId': null}]
      : [
          {'id': 'c1', 'name': 'food', 'userId': null},
          {'id': 'c2', 'name': 'pets', 'userId': 'u'},
          for (var i = 0; i < 40; i++) {'id': 'x$i', 'name': 'extra $i', 'userId': 'u'},
        ];
  @override
  Future<List<Json>> paymentMethods() async => [{'id': 'm1', 'name': 'cash', 'userId': null}];
  @override
  Future<List<Json>> notifications({bool unreadOnly = false}) async => notes;
  @override
  Future<void> markNotificationRead(String id) async {}
  @override
  Future<void> markAllNotificationsRead() async {}
}

class FakeRepo implements ExpenseRepository {
  @override
  Future<List<Expense>> getExpenses({ExpenseCategory? category, DateTime? startDate, DateTime? endDate, double? minAmount, double? maxAmount, String? searchTerm}) async => [];
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError();
}

/// Home page that pushes [page]; lets us test the real back button and pop.
Widget host(FakeApi api, Widget page, {Map<String, WidgetBuilder>? routes}) => MultiProvider(
      providers: [
        Provider<FinanceApi>.value(value: api),
        Provider<ExpenseRepository>.value(value: FakeRepo()),
        ChangeNotifierProvider(create: (_) => PreferencesService(api)),
        ChangeNotifierProvider(create: (_) => AuthService()),
      ],
      child: MaterialApp(
        routes: routes ?? {},
        home: Builder(
          builder: (c) => Scaffold(
            body: Center(child: ElevatedButton(onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => page)), child: const Text('open'))),
          ),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  test('catalog name validation', () {
    expect(validateCatalogName('  ', ['food']), isNull);
    expect(validateCatalogName(' FOOD ', ['food']), contains('already exists'));
    expect(validateCatalogName('Pets', ['food']), isNull);
    expect(validateCatalogName('x' * 51, []), isNotNull);
  });

  test('csv escapes quotes, commas and formulas', () {
    final e = Expense(
        id: '1', amount: 5, description: 'a, "b"', category: ExpenseCategory.food, date: DateTime(2026, 1, 2),
        note: '=SUM(A1)', createdAt: DateTime(2026), updatedAt: DateTime(2026));
    final csv = buildCsv([e], [{'date': '2026-01-03T00:00:00Z', 'category': 'salary', 'description': 'pay', 'amount': '100'}]);
    final lines = csv.split('\r\n');
    expect(lines.length, 3);
    expect(lines[1], startsWith('2026-01-03,income,salary'));
    expect(lines[2], contains('"a, ""b"""'));
    expect(lines[2], contains("'=SUM(A1)"));
  });

  testWidgets('catalog: search, 40+ items, back button pops', (t) async {
    await t.binding.setSurfaceSize(const Size(400, 800));
    await t.pumpWidget(host(FakeApi(), const ManageCatalogScreen()));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Extra 0'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'pets');
    await t.pumpAndSettle();
    expect(find.text('Pets'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'zzz');
    await t.pumpAndSettle();
    expect(find.textContaining('No match'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'food');
    await t.pumpAndSettle();
    expect(find.text('Food'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget); // built-in is locked
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('catalog add sheet flags duplicates live', (t) async {
    await t.binding.setSurfaceSize(const Size(400, 800));
    await t.pumpWidget(host(FakeApi(), const ManageCatalogScreen()));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.text('Add category'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'Pets');
    await t.pumpAndSettle();
    expect(find.textContaining('already exists'), findsOneWidget);
  });

  testWidgets('notifications: groups, unread dot, dismiss, back', (t) async {
    final api = FakeApi();
    final now = DateTime.now().toUtc().toIso8601String();
    api.notes = [
      {'id': 'a', 'type': 'budget_exceeded', 'severity': 'critical', 'message': 'Over food', 'createdAt': now, 'readAt': null},
      {'id': 'b', 'type': 'summary_reminder', 'severity': 'info', 'message': 'Old one', 'createdAt': '2020-01-01T00:00:00Z', 'readAt': '2020-01-02T00:00:00Z'},
    ];
    await t.pumpWidget(host(api, const NotificationsScreen()));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Earlier'), findsOneWidget);
    expect(find.byKey(const ValueKey('unread-dot')), findsOneWidget);
    await t.drag(find.text('Old one'), const Offset(-500, 0));
    await t.pumpAndSettle();
    expect(find.text('Old one'), findsNothing);
    expect(find.text('Earlier'), findsNothing);
    await t.tap(find.text('Mark all read'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('unread-dot')), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('notifications: empty state', (t) async {
    await t.pumpWidget(host(FakeApi(), const NotificationsScreen()));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('You are all caught up'), findsOneWidget);
  });

  testWidgets('register: password hint, toggle, 1.5x font on small screen', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 480));
    await t.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider(create: (_) => AuthService())],
      child: MaterialApp(
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.5)), child: w!),
        home: const RegisterScreen(),
      ),
    ));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byTooltip('Show password').first);
    await t.pump();
    expect(find.textContaining('At least 8 characters'), findsOneWidget);
    await t.tap(find.byTooltip('Show password').first);
    await t.pump();
    expect(find.byTooltip('Hide password'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
