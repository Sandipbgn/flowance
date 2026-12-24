import 'dart:convert';
import 'package:flowance/core/local/currency_conversion.dart';
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/local/entity_specs.dart';
import 'package:flowance/core/local/local_store.dart';
import 'package:flowance/core/sync/outbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _t0 = '2026-01-01T00:00:00.000';

Future<Database> openMem() => databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
    options: OpenDatabaseOptions(version: DBProvider.schemaVersion, onCreate: DBProvider.onCreate, onUpgrade: DBProvider.onUpgrade, singleInstance: false));

void main() {
  sqfliteFfiInit();

  group('Rate math', () {
    test('parse accepts dot or comma and up to 6 decimals', () {
      expect(Rate.parse('0.0075').toString(), '3/400');
      expect(Rate.parse('133,5').toString(), '267/2');
      expect(Rate.parse(' 1.000001 ').num, BigInt.from(1000001));
    });
    test('parse rejects bad input with a message', () {
      for (final s in ['', '0', '0.000', 'abc', '1.2.3', '.', '1.1234567', '1000000.01', '-2']) {
        expect(() => Rate.parse(s), throwsFormatException, reason: s);
      }
      expect(Rate.parse('1000000').isOne, isFalse);
    });
    test('rounds half up to cents, never drifts', () {
      final half = Rate.parse('0.5');
      expect(half.convertCents(5), 3); // 2.5 -> 3
      expect(half.convertCents(-5), -3); // away from zero
      expect(half.convertCents(0), 0);
      expect(Rate.parse('0.0075').convertCents(120000), 900);
      expect(Rate.parse('0.00751').convertAmount(1200), 9.01);
      // 0.1 + 0.2 style drift cannot happen: 10 cents * 3 = 30 cents exactly
      expect(Rate.parse('3').convertCents(10 + 20), 90);
    });
    test('inverse is exact and large values are safe', () {
      final r = Rate.parse('133.5');
      expect(r.inverse.inverse.toString(), r.toString());
      expect(r.inverse.convertCents(13350), 100);
      expect(Rate.parse('1000000').convertCents(kMaxCents), kMaxCents * 1000000);
    });
  });

  group('Engine', () {
    late Database db;
    late LocalStore store;

    Future<void> seed() async {
      Map<String, Object?> stamps() => {'createdAt': _t0, 'updatedAt': _t0};
      await store.create(specExpense, {'id': 'e1', 'amount': 1200.0, 'description': 'Lunch', 'category': 'food', 'date': '2026-12-20', ...stamps()});
      await store.create(specExpense, {'id': 'e2', 'amount': 0.5, 'description': 'Gum', 'category': 'food', 'date': '2026-12-21', ...stamps()});
      await store.create(specIncome, {'id': 'i1', 'amount': 50000.0, 'description': 'Pay', 'category': 'salary', 'date': '2026-12-01', ...stamps()});
      await store.create(specAccount, {'id': 'a1', 'name': 'Cash', 'type': 'cash', 'openingBalance': 1000.0, 'archived': 0, ...stamps()});
      await store.create(specAccount, {'id': 'a2', 'name': 'Bank', 'type': 'bank', 'openingBalance': 0.0, 'archived': 0, ...stamps()});
      await store.create(specTransfer, {'id': 't1', 'fromAccountId': 'a1', 'toAccountId': 'a2', 'amount': 300.0, 'date': '2026-12-02', ...stamps()});
      await store.create(specBudget, {'id': 'b1', 'amount': 8000.0, 'category': 'food', 'month': 12, 'year': 2026, ...stamps()});
      await store.create(specGoal,
          {'id': 'g1', 'name': 'Bike', 'targetAmount': 90000.0, 'currentAmount': 1500.0, 'targetDate': '2027-01-01', ...stamps()});
    }

    Future<double> col(String table, String id, String c) async => ((await db.query(table, where: 'id = ?', whereArgs: [id])).first[c] as num).toDouble();

    setUp(() async {
      DBProvider.opener = openMem;
      await DBProvider().close();
      db = await DBProvider().database;
      store = LocalStore();
      await seed();
    });
    tearDown(() async => DBProvider().close());

    test('converts every table in one go and queues one op per row', () async {
      final progress = <double>[];
      final r = await CurrencyConversion.convert(db, Rate.parse('0.01'), from: 'NPR', to: 'USD', onProgress: progress.add);
      expect(await col('expenses', 'e1', 'amount'), 12.0);
      expect(await col('expenses', 'e2', 'amount'), 0.01); // 0.005 would be 0.00: raised to the server minimum
      expect(await col('income', 'i1', 'amount'), 500.0);
      expect(await col('accounts', 'a1', 'openingBalance'), 10.0);
      expect(await col('accounts', 'a2', 'openingBalance'), 0.0); // unchanged rows are untouched
      expect(await col('transfers', 't1', 'amount'), 3.0);
      expect(await col('budgets', 'b1', 'amount'), 80.0);
      expect(await col('saving_goals', 'g1', 'targetAmount'), 900.0);
      expect(await col('saving_goals', 'g1', 'currentAmount'), 15.0);
      expect(r.changed, 7);
      expect(r.counts.expenses, 2);
      expect(progress.last, 1.0);
      // The seeded rows still had unsynced creates, which coalesce into one create with the new payload.
      final ops = await db.query('outbox');
      expect(ops.length, 8); // 8 rows seeded, 7 changed, still one op per row
      final e1 = ops.firstWhere((o) => o['entityId'] == 'e1');
      expect(e1['op'], 'create');
      expect(jsonDecode(e1['payload'] as String)['amount'], 12.0);
      expect((await CurrencyConversion.activeSnapshot(db))!.toCurrency, 'USD');
    });

    test('a synced row gets an update op', () async {
      await db.delete('outbox');
      await CurrencyConversion.convert(db, Rate.parse('2'), from: 'NPR', to: 'EUR');
      final ops = await db.query('outbox');
      expect(ops.length, 7);
      expect(ops.every((o) => o['op'] == 'update'), isTrue);
    });

    test('undo restores untouched rows, leaves edited and deleted ones, and queues ops', () async {
      await db.delete('outbox');
      await CurrencyConversion.convert(db, Rate.parse('0.01'), from: 'NPR', to: 'USD');
      await db.delete('outbox');
      await store.update(specExpense, 'e1', {'description': 'Lunch!', 'updatedAt': '2026-12-24T10:00:00.000'}); // edited since
      await store.remove(specIncome, 'i1'); // deleted since
      await db.delete('outbox');
      final u = (await CurrencyConversion.undo(db))!;
      expect(u.fromCurrency, 'NPR');
      expect(u.skipped, 2);
      expect(u.restored, 5);
      expect(await col('expenses', 'e1', 'amount'), 12.0); // left
      expect(await col('expenses', 'e2', 'amount'), 0.5);
      expect(await col('accounts', 'a1', 'openingBalance'), 1000.0);
      expect(await col('saving_goals', 'g1', 'currentAmount'), 1500.0);
      expect((await db.query('outbox')).length, 5);
      expect(await CurrencyConversion.activeSnapshot(db), isNull);
      expect(await CurrencyConversion.undo(db), isNull);
    });

    test('snapshot expires after 24h', () async {
      await CurrencyConversion.convert(db, Rate.parse('0.01'), from: 'NPR', to: 'USD');
      expect(await CurrencyConversion.activeSnapshot(db, now: DateTime.now().add(const Duration(hours: 23))), isNotNull);
      expect(await CurrencyConversion.activeSnapshot(db, now: DateTime.now().add(const Duration(hours: 25))), isNull);
      expect(await db.query('currency_snapshot_rows'), isEmpty);
    });

    test('a second conversion replaces the snapshot', () async {
      await CurrencyConversion.convert(db, Rate.parse('0.01'), from: 'NPR', to: 'USD');
      await CurrencyConversion.convert(db, Rate.parse('0.9'), from: 'USD', to: 'EUR');
      final s = (await CurrencyConversion.activeSnapshot(db))!;
      expect((s.fromCurrency, s.toCurrency), ('USD', 'EUR'));
    });

    test('refuses amounts the server would reject, changing nothing', () async {
      await store.create(specExpense,
          {'id': 'big', 'amount': 900000000.0, 'description': 'Villa', 'category': 'other', 'date': '2026-12-01', 'createdAt': _t0, 'updatedAt': _t0});
      await expectLater(CurrencyConversion.convert(db, Rate.parse('2'), from: 'NPR', to: 'EUR'), throwsA(isA<ConversionException>()));
      expect(await col('expenses', 'e1', 'amount'), 1200.0);
      expect(await CurrencyConversion.activeSnapshot(db), isNull);
      // exactly at the limit is fine
      await CurrencyConversion.convert(db, Rate.parse('1.11111'), from: 'NPR', to: 'EUR');
    });

    test('same currency and rate 1 are refused; empty database converts to nothing', () async {
      expect(() => CurrencyConversion.convert(db, Rate.parse('2'), from: 'NPR', to: 'NPR'), throwsA(isA<ConversionException>()));
      expect(() => CurrencyConversion.convert(db, Rate.parse('1'), from: 'NPR', to: 'USD'), throwsA(isA<ConversionException>()));
      await db.delete('expenses');
      await db.delete('income');
      await db.delete('transfers');
      await db.delete('accounts');
      await db.delete('budgets');
      await db.delete('saving_goals');
      final r = await CurrencyConversion.convert(db, Rate.parse('2'), from: 'NPR', to: 'USD');
      expect(r.changed, 0);
    });

    test('thousands of rows convert in chunks with progress', () async {
      final b = db.batch();
      for (var i = 0; i < 2500; i++) {
        b.insert('expenses', {'id': 'x$i', 'amount': 100.0 + i, 'description': 'd', 'category': 'food', 'date': '2026-11-01', 'createdAt': _t0, 'updatedAt': _t0});
      }
      await b.commit(noResult: true);
      final seen = <double>[];
      final r = await CurrencyConversion.convert(db, Rate.parse('0.5'), from: 'NPR', to: 'USD', onProgress: seen.add);
      expect(r.counts.expenses, 2502);
      expect(seen.length, greaterThan(20));
      expect(await col('expenses', 'x1', 'amount'), 50.5);
      expect(await Outbox.count(db, 'pending'), 2500 + 8);
    });

    test('preview uses real data', () async {
      final d = await CurrencyConversion.loadPreview(db, now: DateTime(2026, 12, 24));
      expect(d.counts.total, 8);
      final p = computePreview(d, Rate.parse('0.0075'));
      expect(p.samples.first.title, 'Gum'); // newest first
      expect(p.monthBefore, 1200.5);
      expect(p.monthAfter, 9.01); // 9.00 + 0.01 (0.5*0.0075 = raised to the 0.01 minimum like the real conversion)
      expect(p.raisesTinyAmounts, isTrue);
    });
  });
}
