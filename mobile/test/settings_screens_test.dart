import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/export_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/notification_cache.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/core/repositories/expense_repository.dart';
import 'package:flowance/core/repositories/catalog_repository.dart';
import 'package:flowance/core/repositories/income_repository.dart';
import 'package:flowance/models/account_model.dart';
import 'package:flowance/models/catalog_models.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flowance/models/income_model.dart';
import 'package:flowance/screens/catalog/manage_catalog_screen.dart';
import 'package:flowance/screens/notifications/notifications_screen.dart';
import 'package:flowance/screens/auth/register_screen.dart';

class FakeApi extends FinanceApi {
  FakeApi() : super(ApiClient(AuthService()));
  List<Json> notes = [];
  bool offline = false;
  @override
  Future<List<Json>> notifications({bool unreadOnly = false}) async => offline ? throw Exception('offline') : notes;
  @override
  Future<void> markNotificationRead(String id) async {
    if (offline) throw Exception('offline');
  }
  @override
  Future<void> markAllNotificationsRead() async {
    if (offline) throw Exception('offline');
  }
}

class FakeCats implements CategoryRepository, PaymentMethodRepository {
  final List<Category> cats = [
    Category(id: 'c2', name: 'pets', type: 'expense', sortOrder: 1, createdAt: DateTime(2026)),
    for (var i = 0; i < 40; i++) Category(id: 'x$i', name: 'extra $i', type: 'expense', sortOrder: i + 2, createdAt: DateTime(2026)),
  ];
  final List<String> deleted = [];
  final List<List<String>> reorders = [];
  @override
  Future<Category?> renameCategory(String id, String name) async => null;
  @override
  Future<void> reorderCategories(String type, List<String> orderedIds) async => reorders.add(orderedIds);
  @override
  Future<Category> createCategory(String name, String type) async {
    final c = Category(id: 'new-${cats.length}', name: name, type: type, createdAt: DateTime(2026));
    cats.add(c);
    return c;
  }

  @override
  Future<List<Category>> getCategories({String? type}) async => cats.where((c) => type == null || c.type == type).toList();
  @override
  Future<bool> deleteCategory(String id) async {
    deleted.add(id);
    cats.removeWhere((c) => c.id == id);
    return true;
  }

  @override
  Future<PaymentMethod> createPaymentMethod(String name) async => PaymentMethod(id: 'm', name: name, createdAt: DateTime(2026));
  @override
  Future<List<PaymentMethod>> getPaymentMethods() async => [];
  @override
  Future<bool> deletePaymentMethod(String id) async => true;
}

class FakeIncomes implements IncomeRepository {
  @override
  Future<List<Income>> getIncomes({DateTime? startDate, DateTime? endDate, String? searchTerm}) async => [];
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError();
}

class FakeRepo implements ExpenseRepository {
  @override
  Future<List<Expense>> getExpenses({ExpenseCategory? category, DateTime? startDate, DateTime? endDate, double? minAmount, double? maxAmount, String? searchTerm}) async => [];
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError();
}

/// Home page that pushes [page]; lets us test the real back button and pop.
Widget host(FakeApi api, Widget page, {Map<String, WidgetBuilder>? routes, FakeCats? cats}) => MultiProvider(
      providers: [
        Provider<FinanceApi>.value(value: api),
        Provider<ExpenseRepository>.value(value: FakeRepo()),
        Provider<IncomeRepository>.value(value: FakeIncomes()),
        Provider<CategoryRepository>.value(value: cats ??= FakeCats()),
        Provider<PaymentMethodRepository>.value(value: cats),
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
    final csv = buildCsv([e], [Income(id: 'i', amount: 100, description: 'pay', category: 'salary', date: DateTime(2026, 1, 3), createdAt: DateTime(2026), updatedAt: DateTime(2026))],
        transfers: [Transfer(id: 't', fromAccountId: 'a', toAccountId: 'b', amount: 7, date: DateTime(2026, 1, 4))], accountNames: {'a': 'Cash'});
    final lines = csv.split('\r\n');
    expect(lines.length, 4);
    expect(lines[1], '2026-01-04,transfer,,From Cash to an account,7.0,,');
    expect(lines[2], startsWith('2026-01-03,income,salary'));
    expect(lines[3], contains('"a, ""b"""'));
    expect(lines[3], contains("'=SUM(A1)"));
  });

  testWidgets('catalog: 40+ items in the user order, drag handles, back button pops', (t) async {
    await t.binding.setSurfaceSize(const Size(400, 800));
    await t.pumpWidget(host(FakeApi(), const ManageCatalogScreen()));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Pets'), findsOneWidget);
    expect(find.byKey(const ValueKey('drag_c2')), findsOneWidget);
    expect(find.byType(TextField), findsNothing); // no search: reordering a filtered list is ambiguous
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('catalog: dragging a handle persists the new order', (t) async {
    await t.binding.setSurfaceSize(const Size(400, 800));
    final cats = FakeCats();
    await t.pumpWidget(host(FakeApi(), const ManageCatalogScreen(), cats: cats));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    final g = await t.startGesture(t.getCenter(find.byKey(const ValueKey('drag_c2'))));
    await t.pump(const Duration(milliseconds: 100));
    await g.moveBy(const Offset(0, 140));
    await t.pump(const Duration(milliseconds: 100));
    await g.up();
    await t.pumpAndSettle();
    expect(cats.reorders, hasLength(1));
    expect(cats.reorders.single.indexOf('c2'), greaterThan(0));
    expect(cats.reorders.single.length, 41);
  });

  test('moveItem follows ReorderableListView index rules', () {
    expect(moveItem(['a', 'b', 'c', 'd'], 0, 3), ['b', 'c', 'a', 'd']);
    expect(moveItem(['a', 'b', 'c', 'd'], 3, 0), ['d', 'a', 'b', 'c']);
    expect(moveItem(['a', 'b', 'c'], 0, 3), ['b', 'c', 'a']);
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

  testWidgets('catalog: add and delete are local, work with no connection', (t) async {
    await t.binding.setSurfaceSize(const Size(400, 800));
    final cats = FakeCats();
    await t.pumpWidget(host(FakeApi(), const ManageCatalogScreen(), cats: cats));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.text('Add category'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'Gym');
    await t.pump();
    await t.tap(find.widgetWithText(ElevatedButton, 'Add "Gym"'));
    await t.pumpAndSettle();
    expect(cats.cats.map((c) => c.name), contains('gym'));
    await t.tap(find.byTooltip('Delete Pets'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(TextButton, 'Delete'));
    await t.pumpAndSettle();
    expect(cats.deleted, ['c2']);
    expect(find.text('Undo'), findsOneWidget);
  });

  testWidgets('notifications: opens offline from the saved copy and queues read marks', (t) async {
    SharedPreferences.setMockInitialValues({});
    await NotificationCache.save([
      {'id': 'a', 'type': 'budget_exceeded', 'severity': 'critical', 'message': 'Over food', 'createdAt': DateTime.now().toUtc().toIso8601String(), 'readAt': null},
    ], DateTime(2026, 1, 2, 9, 30));
    final api = FakeApi()..offline = true;
    await t.pumpWidget(host(api, const NotificationsScreen()));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Over food'), findsOneWidget);
    expect(find.byKey(const ValueKey('as-of')), findsOneWidget);
    await t.tap(find.text('Mark all read'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('unread-dot')), findsNothing);
    expect(await NotificationCache.pending(), {'*'});
    // back online: the queued mark is sent and cleared on the next load
    api.offline = false;
    api.notes = [{'id': 'a', 'type': 'budget_exceeded', 'severity': 'critical', 'message': 'Over food', 'createdAt': DateTime.now().toUtc().toIso8601String(), 'readAt': 'x'}];
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(await NotificationCache.pending(), isEmpty);
    expect(find.byKey(const ValueKey('as-of')), findsNothing);
    SharedPreferences.setMockInitialValues({});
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
