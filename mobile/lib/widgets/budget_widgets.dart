import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants/app_theme.dart';
import 'ui.dart';

/// Where a budget stands. [close] starts at the budget's alert threshold.
enum BudgetState { ok, close, over }

class BudgetStat {
  final double limit, spent;
  final int threshold; // percent, 50-100
  const BudgetStat(this.limit, this.spent, {this.threshold = defaultThreshold});

  static const defaultThreshold = 80;

  double get left => limit - spent;
  double get fraction => limit <= 0 ? 0 : spent / limit;
  double get percent => fraction * 100;
  BudgetState get state => spent > limit
      ? BudgetState.over
      : percent >= threshold
          ? BudgetState.close
          : BudgetState.ok;

  /// Higher = more urgent; used to sort the overview.
  double get urgency => (state == BudgetState.over ? 1000 : 0) + percent;
}

/// What can still be spent per day for the rest of [month]/[year], or null if that month
/// is not the current one. Today counts as a day left.
double? dailyAllowance(double left, int month, int year, DateTime now) {
  if (now.month != month || now.year != year) return null;
  final days = DateTime(year, month + 1, 0).day - now.day + 1;
  return left <= 0 ? 0 : left / days;
}

/// Alert threshold per budget id. Local only: the server has no such field.
class BudgetAlerts {
  static String _key(String id) => 'budget_alert_$id';

  static Future<int> get(String id) async {
    final p = await SharedPreferences.getInstance();
    return (p.getInt(_key(id)) ?? BudgetStat.defaultThreshold).clamp(50, 100);
  }

  static Future<Map<String, int>> getAll(Iterable<String> ids) async {
    final p = await SharedPreferences.getInstance();
    return {for (final id in ids) id: (p.getInt(_key(id)) ?? BudgetStat.defaultThreshold).clamp(50, 100)};
  }

  static Future<void> set(String id, int value) async =>
      (await SharedPreferences.getInstance()).setInt(_key(id), value);
}

Color budgetColor(BuildContext context, BudgetState s) => switch (s) {
      BudgetState.over => AppTheme.money(context, income: false),
      BudgetState.close => AppTheme.warningColor,
      BudgetState.ok => AppTheme.indigo,
    };

String budgetLabel(BudgetState s) => switch (s) {
      BudgetState.over => 'Over',
      BudgetState.close => 'Close',
      BudgetState.ok => 'On track',
    };

/// Small status pill. Colour is never the only signal: it carries an icon and a word.
class StatusChip extends StatelessWidget {
  final BudgetState state;
  const StatusChip(this.state, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = state == BudgetState.ok ? AppTheme.money(context, income: true) : budgetColor(context, state);
    final icon = switch (state) {
      BudgetState.over => Icons.error_outline,
      BudgetState.close => Icons.warning_amber_rounded,
      BudgetState.ok => Icons.check_circle_outline,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.withOpacity(AppTheme.isDark(context) ? 0.22 : 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 13, color: c),
        const SizedBox(width: 4),
        Text(budgetLabel(state), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c)),
      ]),
    );
  }
}

/// Grey placeholder block for skeleton loading.
class SkeletonBlock extends StatelessWidget {
  final double height;
  final double? width;
  const SkeletonBlock({super.key, required this.height, this.width});

  @override
  Widget build(BuildContext context) => Container(
        height: height,
        width: width,
        decoration: BoxDecoration(color: AppTheme.track(context), borderRadius: BorderRadius.circular(16)),
      );
}

/// Message + "Try again", centred, scrollable so pull-to-refresh still works.
class ErrorRetry extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const ErrorRetry({super.key, required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(32),
        children: [
          const SizedBox(height: 48),
          Icon(Icons.cloud_off_outlined, size: 48, color: AppTheme.sub(context)),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 16),
          Center(child: OutlinedButton(onPressed: onRetry, child: const Text('Try again'))),
        ],
      );
}

/// Searchable single-choice sheet; stays usable with 50+ options.
/// Returns the chosen option, or null if dismissed.
Future<String?> pickCategory(BuildContext context, {required List<String> options, String? selected, String title = 'Choose a category'}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _CategorySheet(options: options, selected: selected, title: title),
  );
}

class _CategorySheet extends StatefulWidget {
  final List<String> options;
  final String? selected;
  final String title;
  const _CategorySheet({required this.options, required this.selected, required this.title});

  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = widget.options.where((o) => o.toLowerCase().contains(q)).toList();
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(alignment: Alignment.centerLeft, child: Text(widget.title, style: theme.textTheme.titleLarge)),
          ),
          if (widget.options.length > 6)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(inputFormatters: [LengthLimitingTextInputFormatter(100)],
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search categories'),
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
          Expanded(
            child: list.isEmpty
                ? Center(child: Text('No category matches "${_q.trim()}".', style: theme.textTheme.bodySmall))
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final c = list[i];
                      final v = catVisual(c);
                      return ListTile(
                        leading: IconTile(icon: v.icon, color: v.color, size: 38),
                        title: Text(capitalize(c), maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: c == widget.selected ? const Icon(Icons.check, color: AppTheme.indigo) : null,
                        onTap: () => Navigator.pop(context, c),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
