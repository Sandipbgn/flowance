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

/// Which of the last [n] calendar days (oldest first, today last) have at least one dated entry.
List<bool> lastDaysLogged(Iterable<DateTime> dates, DateTime today, {int n = 7}) {
  int key(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
  final days = {for (final d in dates) key(d)};
  return [for (var i = n - 1; i >= 0; i--) days.contains(key(DateTime(today.year, today.month, today.day - i)))];
}

/// A null field means that query failed: the page shows "—" for it.
class ProfileStats {
  final int? transactions, streak, accounts, bills;

  /// Last 7 days, oldest first, today last. Null when the entries could not be read.
  final List<bool>? week;
  const ProfileStats({this.transactions, this.streak, this.accounts, this.bills, this.week});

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
    final dates = both ? [...e.map((x) => x.date), ...i.map((x) => x.date)] : <DateTime>[];
    final today = now ?? DateTime.now();
    return ProfileStats(
      transactions: both ? e.length + i.length : null,
      streak: both ? loggingStreak(dates, today) : null,
      week: both ? lastDaysLogged(dates, today) : null,
      accounts: a == null ? null : activeAccounts(a).length,
      bills: b,
    );
  }
}
