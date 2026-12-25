import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import '../sync/outbox.dart';
import 'package:uuid/uuid.dart';
import 'entity_specs.dart';
import 'tx_history.dart';

/// Server limit for every money field (DTOs: @Max(1_000_000_000), 2 decimals), in cents.
const kMaxCents = 100000000000;

/// Largest rate the sheet accepts.
const kMaxRate = 1000000;

/// How long an undo snapshot lives.
const kUndoWindow = Duration(hours: 24);

class ConversionException implements Exception {
  final String message;
  ConversionException(this.message);
  @override
  String toString() => message;
}

/// An exchange rate as an exact fraction, so no double ever touches the money math (DECISIONS D2 / phase4-currency).
class Rate {
  final BigInt num, den;
  Rate._(this.num, this.den);
  factory Rate(BigInt n, BigInt d) {
    final g = n.gcd(d);
    return Rate._(n ~/ g, d ~/ g);
  }

  /// Parses user text such as "0.0075" or "133,5". Throws [FormatException] with a message fit for the user.
  factory Rate.parse(String text) {
    final s = text.trim().replaceAll(' ', '').replaceAll(',', '.');
    if (s.isEmpty) throw const FormatException('Enter the exchange rate.');
    if (!RegExp(r'^\d*\.?\d*$').hasMatch(s) || s == '.') throw const FormatException('Use digits and one decimal point only.');
    final parts = s.split('.');
    final frac = parts.length > 1 ? parts[1] : '';
    if (frac.length > 6) throw const FormatException('Use at most 6 decimals.');
    final whole = parts[0].isEmpty ? '0' : parts[0];
    final n = BigInt.parse('$whole$frac');
    if (n == BigInt.zero) throw const FormatException('The rate must be more than 0.');
    final r = Rate(n, BigInt.from(10).pow(frac.length));
    if (r.num > BigInt.from(kMaxRate) * r.den) throw const FormatException('That rate is too large. Check it and try again.');
    return r;
  }

  Rate get inverse => Rate(den, num);
  bool get isOne => num == den;

  /// cents × rate rounded half up (half away from zero for negatives), exact.
  int convertCents(int cents) {
    final a = BigInt.from(cents.abs());
    final q = (a * num * BigInt.two + den) ~/ (den * BigInt.two);
    return cents < 0 ? -q.toInt() : q.toInt();
  }

  /// Whole-rupee style helper: amount (double, ≤2 decimals) → converted amount.
  double convertAmount(double amount) => convertCents(toCents(amount)) / 100;

  @override
  String toString() => '$num/$den';
}

int toCents(num amount) => (amount * 100).round();

/// Per table: the converted columns and whether the server requires a positive value.
class _Tab {
  final EntitySpec spec;
  final Map<String, bool> cols; // column -> must stay > 0
  const _Tab(this.spec, this.cols);
}

final _tabs = <_Tab>[
  _Tab(specExpense, {'amount': true}),
  _Tab(specIncome, {'amount': true}),
  _Tab(specTransfer, {'amount': true}),
  _Tab(specAccount, {'openingBalance': false}),
  _Tab(specBudget, {'amount': true}),
  _Tab(specGoal, {'targetAmount': true, 'currentAmount': false}),
];

/// Cents for a stored value after [rate]; positive-only columns never fall to zero (server rejects 0).
int _newCents(Object? v, Rate rate, bool positive) {
  final c = toCents((v as num?) ?? 0);
  final n = rate.convertCents(c);
  return positive && c > 0 && n < 1 ? 1 : n;
}

/// DDL for the undo snapshot (schema v8). Called from the DB provider.
Future<void> createCurrencySnapshotTables(DatabaseExecutor db) async {
  await db.execute('CREATE TABLE IF NOT EXISTS currency_snapshot (id INTEGER PRIMARY KEY, fromCurrency TEXT NOT NULL, '
      'toCurrency TEXT NOT NULL, rate TEXT NOT NULL, createdAt TEXT NOT NULL, expiresAt TEXT NOT NULL, rowCount INTEGER NOT NULL)');
  await db.execute('CREATE TABLE IF NOT EXISTS currency_snapshot_rows (entity TEXT NOT NULL, entityId TEXT NOT NULL, '
      'oldValues TEXT NOT NULL, convertedAt TEXT NOT NULL, PRIMARY KEY (entity, entityId))');
}

Future<void> clearCurrencySnapshot(DatabaseExecutor x) async {
  await x.delete('currency_snapshot');
  await x.delete('currency_snapshot_rows');
}

class ConversionCounts {
  final int expenses, income, transfers, accounts, budgets, goals;
  const ConversionCounts({this.expenses = 0, this.income = 0, this.transfers = 0, this.accounts = 0, this.budgets = 0, this.goals = 0});
  int get transactions => expenses + income;
  int get total => expenses + income + transfers + accounts + budgets + goals;
}

/// Raw numbers read once from the database so the sheet can recompute its preview for every keystroke without I/O.
class PreviewData {
  final ConversionCounts counts;

  /// Newest transactions.
  final List<({String title, double amount, bool income})> samples;

  /// This month's expense amounts (cents).
  final List<int> monthExpenseCents;

  /// Largest stored amount over every converted column (cents), smallest positive one (cents).
  final int maxCents, minPositiveCents;
  const PreviewData({
    required this.counts,
    this.samples = const [],
    this.monthExpenseCents = const [],
    this.maxCents = 0,
    this.minPositiveCents = 0,
  });
}

class ConversionPreview {
  final List<({String title, double before, double after, bool income})> samples;
  final double monthBefore, monthAfter;
  final int overLimit; // 0 or 1: the largest amount would pass the server limit
  final bool raisesTinyAmounts;
  const ConversionPreview(this.samples, this.monthBefore, this.monthAfter, this.overLimit, this.raisesTinyAmounts);
}

ConversionPreview computePreview(PreviewData d, Rate rate) {
  int sum(Iterable<int> xs) => xs.fold(0, (a, b) => a + b);
  int pos(int c) => _newCents(c / 100, rate, true); // same rule as the real conversion
  return ConversionPreview(
    [for (final s in d.samples) (title: s.title, before: s.amount, after: pos(toCents(s.amount)) / 100, income: s.income)],
    sum(d.monthExpenseCents) / 100,
    sum(d.monthExpenseCents.map(pos)) / 100,
    rate.convertCents(d.maxCents) > kMaxCents ? 1 : 0,
    d.minPositiveCents > 0 && rate.convertCents(d.minPositiveCents) < 1,
  );
}

class ConversionResult {
  final int changed;
  final ConversionCounts counts;
  const ConversionResult(this.changed, this.counts);
}

class UndoResult {
  final int restored, skipped;
  final String fromCurrency;
  const UndoResult(this.restored, this.skipped, this.fromCurrency);
}

class SnapshotInfo {
  final String fromCurrency, toCurrency;
  final DateTime createdAt, expiresAt;
  final int rowCount;
  const SnapshotInfo(this.fromCurrency, this.toCurrency, this.createdAt, this.expiresAt, this.rowCount);
}

/// Currency conversion on the local database (all offline; the outbox ships it like any edit).
class CurrencyConversion {
  static bool _busy = false;
  static const _chunk = 100;

  static Future<PreviewData> loadPreview(Database db, {DateTime? now}) async {
    final n = now ?? DateTime.now();
    Future<int> count(String t) async => Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $t')) ?? 0;
    final counts = ConversionCounts(
      expenses: await count('expenses'),
      income: await count('income'),
      transfers: await count('transfers'),
      accounts: await count('accounts'),
      budgets: await count('budgets'),
      goals: await count('saving_goals'),
    );
    final ex = await db.query('expenses', columns: ['description', 'amount', 'date', 'createdAt'], orderBy: 'date DESC, createdAt DESC', limit: 3);
    final inc = await db.query('income', columns: ['description', 'amount', 'date', 'createdAt'], orderBy: 'date DESC, createdAt DESC', limit: 3);
    final all = [
      for (final r in ex) (r, false),
      for (final r in inc) (r, true),
    ]..sort((a, b) => '${b.$1['date']}${b.$1['createdAt']}'.compareTo('${a.$1['date']}${a.$1['createdAt']}'));
    final monthStart = '${n.year}-${n.month.toString().padLeft(2, '0')}-01';
    final month = await db.query('expenses', columns: ['amount'], where: 'date >= ?', whereArgs: [monthStart]);
    var maxC = 0, minP = 0;
    for (final t in _tabs) {
      for (final col in t.cols.keys) {
        final r = (await db.rawQuery('SELECT MAX($col) AS mx, MIN(CASE WHEN $col > 0 THEN $col END) AS mn FROM ${t.spec.table}')).first;
        if (r['mx'] is num) maxC = maxC < toCents(r['mx'] as num) ? toCents(r['mx'] as num) : maxC;
        if (r['mn'] is num) {
          final m = toCents(r['mn'] as num);
          if (m > 0 && (minP == 0 || m < minP)) minP = m;
        }
      }
    }
    return PreviewData(
      counts: counts,
      samples: [
        for (final e in all.take(3)) (title: '${e.$1['description']}', amount: ((e.$1['amount'] as num?) ?? 0).toDouble(), income: e.$2)
      ],
      monthExpenseCents: [for (final r in month) toCents((r['amount'] as num?) ?? 0)],
      maxCents: maxC,
      minPositiveCents: minP,
    );
  }

  /// Throws [ConversionException] when a converted value would be rejected by the server.
  static Future<void> preflight(Database db, Rate rate) async {
    final d = await loadPreview(db);
    if (computePreview(d, rate).overLimit > 0) {
      throw ConversionException('Some amounts would be larger than 1,000,000,000 after converting. '
          'Check the rate, or choose "My amounts are already in the new currency".');
    }
  }

  static Future<SnapshotInfo?> activeSnapshot(Database db, {DateTime? now}) async {
    final rows = await db.query('currency_snapshot', limit: 1);
    if (rows.isEmpty) return null;
    final r = rows.first;
    final exp = DateTime.parse(r['expiresAt'] as String);
    if (!(now ?? DateTime.now()).isBefore(exp)) {
      await db.transaction(clearCurrencySnapshot);
      return null;
    }
    return SnapshotInfo(r['fromCurrency'] as String, r['toCurrency'] as String, DateTime.parse(r['createdAt'] as String), exp, r['rowCount'] as int);
  }

  /// Multiplies every stored amount by [rate] in ONE transaction, queueing an outbox upsert per changed row and
  /// saving the old values for [undo]. [onProgress] gets 0..1.
  static Future<ConversionResult> convert(Database db, Rate rate,
      {required String from, required String to, void Function(double)? onProgress, DateTime? now}) async {
    if (from == to) throw ConversionException('That is already your currency.');
    if (rate.isOne) throw ConversionException('A rate of 1 changes nothing.');
    if (_busy) throw ConversionException('Another conversion is running. Wait a moment.');
    _busy = true;
    try {
      await preflight(db, rate);
      final clock = now ?? DateTime.now();
      final stamp = clock.toIso8601String();
      final total = (await loadPreview(db, now: clock)).counts.total;
      var done = 0, changed = 0;
      final per = <String, int>{};
      final batchId = const Uuid().v4(); // one history batch per conversion run
      await db.transaction((t) async {
        await clearCurrencySnapshot(t);
        for (final tab in _tabs) {
          final rows = await t.query(tab.spec.table);
          for (var i = 0; i < rows.length; i++) {
            final r = rows[i];
            final before = <String, Object?>{}, after = <String, Object?>{};
            tab.cols.forEach((col, positive) {
              final c = toCents((r[col] as num?) ?? 0), n = _newCents(r[col], rate, positive);
              if (n != c) {
                before[col] = r[col];
                after[col] = n / 100;
              }
            });
            if (after.isNotEmpty) {
              after['updatedAt'] = stamp;
              await t.update(tab.spec.table, after, where: 'id = ?', whereArgs: [r['id']]);
              await t.insert('currency_snapshot_rows',
                  {'entity': tab.spec.entity, 'entityId': r['id'], 'oldValues': jsonEncode(before), 'convertedAt': stamp});
              final row = (await t.query(tab.spec.table, where: 'id = ?', whereArgs: [r['id']])).first;
              await Outbox.append(t, entity: tab.spec.entity, id: r['id'] as String, op: 'update', payload: tab.spec.toData(row));
              if (tracksHistory(tab.spec)) {
                await TxHistory.log(t, tab.spec, r['id'] as String, 'update', before: r, after: row, source: 'currency', batchId: batchId, now: clock);
              }
              changed++;
              per[tab.spec.entity] = (per[tab.spec.entity] ?? 0) + 1;
            }
            done++;
            if (done % _chunk == 0) {
              onProgress?.call(total == 0 ? 1 : done / total);
              await Future<void>.delayed(Duration.zero); // let the UI draw the progress bar
            }
          }
        }
        await t.insert('currency_snapshot', {
          'id': 1,
          'fromCurrency': from,
          'toCurrency': to,
          'rate': rate.toString(),
          'createdAt': stamp,
          'expiresAt': clock.add(kUndoWindow).toIso8601String(),
          'rowCount': changed,
        });
      });
      await TxHistory.prune(db, now: clock);
      onProgress?.call(1);
      Outbox.notifyChanged();
      return ConversionResult(
          changed,
          ConversionCounts(
              expenses: per['expense'] ?? 0,
              income: per['income'] ?? 0,
              transfers: per['transfer'] ?? 0,
              accounts: per['account'] ?? 0,
              budgets: per['budget'] ?? 0,
              goals: per['goal'] ?? 0));
    } finally {
      _busy = false;
    }
  }

  /// Restores rows that were not edited (or deleted) since; the others are counted in [UndoResult.skipped].
  /// Returns null when there is nothing to undo (none, or expired).
  static Future<UndoResult?> undo(Database db, {DateTime? now}) async {
    if (_busy) throw ConversionException('Another conversion is running. Wait a moment.');
    _busy = true;
    try {
      final info = await activeSnapshot(db, now: now);
      if (info == null) return null;
      final stamp = (now ?? DateTime.now()).toIso8601String();
      var restored = 0, skipped = 0;
      final batchId = const Uuid().v4();
      await db.transaction((t) async {
        for (final s in await t.query('currency_snapshot_rows')) {
          final spec = specsByEntity[s['entity']]!;
          final id = s['entityId'] as String;
          final cur = await t.query(spec.table, where: 'id = ?', whereArgs: [id]);
          if (cur.isEmpty || cur.first['updatedAt'] != s['convertedAt']) {
            skipped++;
            continue;
          }
          final old = Map<String, Object?>.from(jsonDecode(s['oldValues'] as String) as Map)..['updatedAt'] = stamp;
          await t.update(spec.table, old, where: 'id = ?', whereArgs: [id]);
          final row = (await t.query(spec.table, where: 'id = ?', whereArgs: [id])).first;
          await Outbox.append(t, entity: spec.entity, id: id, op: 'update', payload: spec.toData(row));
          if (tracksHistory(spec)) {
            // Logged as a revert of the conversion entry, so the activity log shows it as already undone.
            final open = await t.query('tx_history',
                columns: ['id'], where: "txId = ? AND source = 'currency' AND action = 'update' AND revertedBy IS NULL", whereArgs: [id], orderBy: 'id DESC', limit: 1);
            final newId = await TxHistory.log(t, spec, id, 'revert', before: cur.first, after: row, source: 'currency', batchId: batchId);
            if (open.isNotEmpty) await t.update('tx_history', {'revertedBy': newId}, where: 'id = ?', whereArgs: [open.first['id']]);
          }
          restored++;
        }
        await clearCurrencySnapshot(t);
      });
      Outbox.notifyChanged();
      return UndoResult(restored, skipped, info.fromCurrency);
    } finally {
      _busy = false;
    }
  }
}
