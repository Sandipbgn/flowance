import '../../core/local/local_attachment_repository.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/repositories/income_repository.dart';
import '../../models/account_model.dart';

/// Consecutive calendar days, ending today, with at least one dated entry. If nothing is logged
/// today yet the streak ending yesterday still counts (the day is not over). Future dates are ignored.
int loggingStreak(Iterable<DateTime> dates, DateTime today) {
  int key(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
  final days = {for (final d in dates) key(d)};
  var day = DateTime(today.year, today.month, today.day);
  if (!days.contains(key(day))) day = DateTime(day.year, day.month, day.day - 1);
  var n = 0;
  while (days.contains(key(day))) {
    n++;
    day = DateTime(day.year, day.month, day.day - 1); // calendar arithmetic: DST cannot skip a day
  }
  return n;
}

/// A null field means that query failed: the page shows "—" for it.
class ProfileStats {
  final int? transactions, streak, accounts, bills;
  const ProfileStats({this.transactions, this.streak, this.accounts, this.bills});

  /// Local database only: works offline.
  static Future<ProfileStats> load(ExpenseRepository expenses, IncomeRepository incomes, AccountRepository accounts, LocalAttachmentRepository attachments,
      {DateTime? now}) async {
    Future<T?> safe<T>(Future<T> Function() f) async {
      try {
        return await f();
      } catch (_) {
        return null;
      }
    }

    final e = await safe(() => expenses.getExpenses());
    final i = await safe(() => incomes.getIncomes());
    final a = await safe(() => accounts.getAccounts());
    final b = await safe(attachments.count);
    final both = e != null && i != null;
    return ProfileStats(
      transactions: both ? e.length + i.length : null,
      streak: both ? loggingStreak([...e.map((x) => x.date), ...i.map((x) => x.date)], now ?? DateTime.now()) : null,
      accounts: a == null ? null : activeAccounts(a).length,
      bills: b,
    );
  }
}
