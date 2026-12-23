import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../models/expense_model.dart';
import '../repositories/expense_repository.dart';
import 'finance_api.dart';

String _cell(Object? v) {
  var s = '${v ?? ''}';
  // Stop spreadsheet formula injection from user-typed text.
  if (s.isNotEmpty && '=+-@\t\r'.contains(s[0]) && double.tryParse(s) == null) s = "'$s";
  return s.contains(RegExp(r'[",\n\r]')) ? '"${s.replaceAll('"', '""')}"' : s;
}

String _day(DateTime d) => d.toIso8601String().split('T').first;

/// CSV of every transaction: date,type,category,description,amount,method,note.
String buildCsv(List<Expense> expenses, List<Json> incomes) {
  final rows = <(String, List<Object?>)>[
    for (final e in expenses)
      (_day(e.date), [_day(e.date), 'expense', e.categoryKey, e.description, e.amount, e.paymentMethod, e.note]),
    for (final i in incomes)
      (
        '${i['date'] ?? ''}'.split('T').first,
        ['${i['date'] ?? ''}'.split('T').first, 'income', i['category'], i['description'], i['amount'], i['receivingMethod'], i['note']],
      ),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  return [
    'date,type,category,description,amount,method,note',
    for (final r in rows) r.$2.map(_cell).join(','),
  ].join('\r\n');
}

/// Writes the CSV to a temp file and opens the share sheet. Returns the row
/// count, or throws if the expenses cannot be read. Income is best-effort (server only).
Future<int> exportTransactions(ExpenseRepository repo, FinanceApi api) async {
  final expenses = await repo.getExpenses();
  var incomes = <Json>[];
  try {
    incomes = await api.incomes();
  } catch (_) {/* offline: export what is on the device */}
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$_prefix${_day(DateTime.now())}.csv');
  try {
    await file.writeAsString(buildCsv(expenses, incomes));
    await Share.shareXFiles([XFile(file.path, mimeType: 'text/csv')], subject: 'Flowance transactions');
  } finally {
    // The plain-text copy must not outlive the share sheet.
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
  return expenses.length + incomes.length;
}

const _prefix = 'flowance-transactions-';

/// Deletes any export left behind (app killed while sharing). Called at startup and on logout.
Future<void> deleteExportFiles() async {
  final dir = await getTemporaryDirectory();
  await for (final e in dir.list()) {
    final name = e.path.split(Platform.pathSeparator).last;
    if (e is File && name.startsWith(_prefix) && name.endsWith('.csv')) await e.delete();
  }
}
