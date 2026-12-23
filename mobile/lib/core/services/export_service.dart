import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../models/account_model.dart';
import '../../models/expense_model.dart';
import '../../models/income_model.dart';
import '../repositories/account_repository.dart';
import '../repositories/expense_repository.dart';
import '../repositories/income_repository.dart';
import '../repositories/transfer_repository.dart';

String _cell(Object? v) {
  var s = '${v ?? ''}';
  // Stop spreadsheet formula injection from user-typed text.
  if (s.isNotEmpty && '=+-@\t\r'.contains(s[0]) && double.tryParse(s) == null) s = "'$s";
  return s.contains(RegExp(r'[",\n\r]')) ? '"${s.replaceAll('"', '""')}"' : s;
}

String _day(DateTime d) => d.toIso8601String().split('T').first;

/// CSV of every transaction: date,type,category,description,amount,method,note.
/// Transfers are listed as type `transfer` (account names in the description).
String buildCsv(List<Expense> expenses, List<Income> incomes, {List<Transfer> transfers = const [], Map<String, String> accountNames = const {}}) {
  String name(String id) => accountNames[id] ?? 'an account';
  final rows = <(String, List<Object?>)>[
    for (final e in expenses)
      (_day(e.date), [_day(e.date), 'expense', e.categoryKey, e.description, e.amount, e.paymentMethod, e.note]),
    for (final i in incomes)
      (_day(i.date), [_day(i.date), 'income', i.category, i.description, i.amount, i.receivingMethod, i.note]),
    for (final t in transfers)
      (_day(t.date), [_day(t.date), 'transfer', '', 'From ${name(t.fromAccountId)} to ${name(t.toAccountId)}', t.amount, '', t.note]),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  return [
    'date,type,category,description,amount,method,note',
    for (final r in rows) r.$2.map(_cell).join(','),
  ].join('\r\n');
}

/// Writes the CSV (built from the local database only, so it works offline) to a temp file and opens the
/// share sheet. Returns the row count, or throws if the data cannot be read.
Future<int> exportTransactions(ExpenseRepository expenses, IncomeRepository incomes, TransferRepository transfers, AccountRepository accounts) async {
  final ex = await expenses.getExpenses(), inc = await incomes.getIncomes(), tr = await transfers.getTransfers();
  final names = {for (final a in await accounts.getAccounts()) a.id: a.name};
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$_prefix${_day(DateTime.now())}.csv');
  try {
    await file.writeAsString(buildCsv(ex, inc, transfers: tr, accountNames: names));
    await Share.shareXFiles([XFile(file.path, mimeType: 'text/csv')], subject: 'Flowance transactions');
  } finally {
    // The plain-text copy must not outlive the share sheet.
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
  return ex.length + inc.length + tr.length;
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
