import 'package:flowance/core/constants/app_theme.dart';
import 'package:flowance/core/local/currency_conversion.dart';
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/local/entity_specs.dart';
import 'package:flowance/core/local/local_store.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/widgets/currency_change_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Api extends FinanceApi {
  _Api() : super(ApiClient(AuthService()));
  @override
  Future<Json> updatePreferences(Json changes) async => changes;
}

Future<Database> _open() => databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
    options: OpenDatabaseOptions(version: DBProvider.schemaVersion, onCreate: DBProvider.onCreate, onUpgrade: DBProvider.onUpgrade, singleInstance: false));

void main() {
  sqfliteFfiInit();
  late Database db;
  late PreferencesService prefs;
  CurrencyChangeOutcome? result;
  var backups = 0;

  Future<void> real(WidgetTester t, [int ms = 200]) async {
    await t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    await t.pump();
  }

  Future<void> open(WidgetTester t,
      {bool dark = false, double scale = 1, Future<void> Function()? before, Size size = const Size(390, 800)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: Builder(
        builder: (c) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async => result = await showModalBottomSheet<CurrencyChangeOutcome>(
                context: c,
                isScrollControlled: true,
                useSafeArea: true,
                enableDrag: false,
                builder: (_) => CurrencyChangeSheet(
                    from: 'NPR', to: 'USD', db: db, prefs: prefs, beforeConvert: before, onBackup: () async => backups++),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await real(t);
  }

  Future<void> pickConvert(WidgetTester t) async {
    await t.ensureVisible(find.text('Convert my existing amounts'));
    await t.tap(find.text('Convert my existing amounts'));
    await t.pumpAndSettle();
  }

  Future<void> typeRate(WidgetTester t, String v) async {
    await t.enterText(find.byType(TextField), v);
    await real(t, 50);
    await t.pumpAndSettle();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = PreferencesService(_Api());
    result = null;
    backups = 0;
    DBProvider.opener = _open;
    await DBProvider().close();
    db = (await DBProvider().database);
    final s = LocalStore();
    const st = {'createdAt': '2026-01-01T00:00:00.000', 'updatedAt': '2026-01-01T00:00:00.000'};
    final n = DateTime.now();
    final today = '${n.year}-${n.month.toString().padLeft(2, '0')}-01';
    await s.create(specExpense, {'id': 'e1', 'amount': 1200.0, 'description': 'Lunch', 'category': 'food', 'date': today, ...st});
    await s.create(specIncome, {'id': 'i1', 'amount': 50000.0, 'description': 'Pay', 'category': 'salary', 'date': today, ...st});
    await s.create(specAccount, {'id': 'a1', 'name': 'Cash', 'type': 'cash', 'openingBalance': 1000.0, 'archived': 0, ...st});
  });
  tearDown(() async => DBProvider().close());

  Future<double> amount(String table, String c) async => ((await db.query(table)).first[c] as num).toDouble();

  testWidgets('A: only relabels, amounts untouched, no conversion', (t) async {
    await open(t);
    expect(find.textContaining('Only the symbol changes'), findsOneWidget);
    expect(find.textContaining('Otherwise your history will be wrong'), findsOneWidget);
    await t.tap(find.text('Change symbol to USD'));
    await real(t);
    await t.pumpAndSettle();
    expect(prefs.currency, 'USD');
    expect(result!.converted, isNull);
    expect(await t.runAsync(() => amount('expenses', 'amount')), 1200.0);
  });

  testWidgets('B: preview shows real data, rounding note and counts', (t) async {
    await open(t);
    await pickConvert(t);
    expect(find.text("Use today's rate from your bank or a currency site."), findsOneWidget);
    expect(find.text('Review conversion'), findsOneWidget);
    await typeRate(t, '0.0075');
    expect(find.textContaining('Lunch: Rs 1,200 → \$9'), findsOneWidget);
    expect(find.textContaining('Spent this month: Rs 1,200 → \$9'), findsOneWidget);
    expect(find.text('This changes 2 transactions, 0 transfers, 1 accounts, 0 budgets, 0 goals.'), findsOneWidget);
    expect(find.textContaining('rounded to cents'), findsOneWidget);
    expect(find.textContaining('mixed amounts'), findsOneWidget);
    // swap flips the labels
    await t.tap(find.byTooltip('Swap direction'));
    await t.pump();
    expect(find.text('1 USD ='), findsOneWidget);
  });

  testWidgets('B: validation errors block review', (t) async {
    await open(t);
    await pickConvert(t);
    Future<void> expectBlocked(String input, String msg) async {
      await typeRate(t, input);
      expect(find.textContaining(msg), findsOneWidget, reason: input);
      expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Review conversion')).onPressed, isNull);
    }

    await expectBlocked('0', 'more than 0');
    await expectBlocked('1', 'changes nothing');
    await expectBlocked('0.1234567', 'at most 6 decimals');
    await expectBlocked('5000000', 'too large');
    await typeRate(t, '1000000'); // allowed, but 50,000 * 1,000,000 passes the server limit
    expect(find.textContaining('would pass 1,000,000,000'), findsWidgets);
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Review conversion')).onPressed, isNull);
  });

  testWidgets('B: confirm step, backup, convert', (t) async {
    await open(t);
    await pickConvert(t);
    await typeRate(t, '0.0075');
    await t.ensureVisible(find.text('Review conversion'));
    await t.tap(find.text('Review conversion'));
    await t.pumpAndSettle();
    expect(find.text('This rewrites all your amounts'), findsOneWidget);
    await t.tap(find.text('Export a backup first'));
    await t.pump();
    expect(backups, 1);
    await t.ensureVisible(find.text('Convert'));
    await t.tap(find.text('Convert'));
    await real(t, 600);
    await t.pumpAndSettle();
    expect(prefs.currency, 'USD');
    expect(result!.converted!.changed, 3);
    expect(await t.runAsync(() => amount('expenses', 'amount')), 9.0);
    expect(await t.runAsync(() => CurrencyConversion.activeSnapshot(db)), isNotNull);
  });

  testWidgets('B: still converts when the pre-sync fails (offline)', (t) async {
    await open(t, before: () async => throw Exception('offline'));
    await pickConvert(t);
    await typeRate(t, '0.01');
    await t.ensureVisible(find.text('Review conversion'));
    await t.tap(find.text('Review conversion'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Convert'));
    await t.tap(find.text('Convert'));
    await real(t, 600);
    await t.pumpAndSettle();
    expect(result!.converted!.changed, 3);
    expect(await t.runAsync(() => amount('expenses', 'amount')), 12.0);
  });

  for (final dark in [false, true]) {
    testWidgets('1.5x text on a small phone does not overflow (${dark ? 'dark' : 'light'})', (t) async {
      await open(t, dark: dark, scale: 1.5, size: const Size(320, 640));
      await pickConvert(t);
      await typeRate(t, '0.0075');
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.text('Review conversion'));
      await t.ensureVisible(find.text('Review conversion'));
    await t.tap(find.text('Review conversion'));
      await t.pumpAndSettle();
      expect(find.text('This rewrites all your amounts'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
