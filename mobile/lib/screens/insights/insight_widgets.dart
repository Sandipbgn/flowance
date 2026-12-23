import 'package:flutter/material.dart';
import '../../core/constants/app_theme.dart';

/// Paired income (green) and expense (red) bars, one pair per bucket, with a one-letter label under each.
class IncomeExpenseBars extends StatelessWidget {
  final List<({String label, double income, double expenses})> buckets;
  final double height;
  const IncomeExpenseBars({super.key, required this.buckets, this.height = 110});

  @override
  Widget build(BuildContext context) {
    final max = buckets.fold<double>(0, (m, b) => b.income > m ? b.income : (b.expenses > m ? b.expenses : m));
    final green = AppTheme.money(context, income: true), red = AppTheme.money(context, income: false);
    Widget bar(double v, Color c) => Container(
          width: buckets.length > 12 ? 5 : 8,
          height: max <= 0 ? 2 : (v / max * height).clamp(v > 0 ? 3.0 : 0.0, height),
          decoration: BoxDecoration(color: c, borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
        );
    return Semantics(
      label: 'Income and expenses per ${buckets.length > 7 ? 'week or month' : 'day'}',
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final b in buckets)
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                height: height,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [bar(b.income, green), const SizedBox(width: 2), bar(b.expenses, red)]),
              ),
              const SizedBox(height: 4),
              Text(b.label, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
      ]),
    );
  }
}

/// Arrow + colour + words, so the change never relies on colour alone.
/// For spending, up is bad (red) and down is good (green).
class SpendDelta extends StatelessWidget {
  final double? pct;
  final String vs;
  const SpendDelta(this.pct, this.vs, {super.key});

  @override
  Widget build(BuildContext context) {
    final p = pct;
    if (p == null) return Text('New, nothing $vs', style: Theme.of(context).textTheme.bodySmall);
    final r = p.abs().round();
    if (r == 0) return Text('Same as $vs', style: Theme.of(context).textTheme.bodySmall);
    final up = p > 0;
    final c = AppTheme.money(context, income: !up);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(up ? Icons.arrow_upward : Icons.arrow_downward, size: 12, color: c),
      const SizedBox(width: 2),
      Flexible(child: Text('$r% ${up ? 'more' : 'less'} than $vs', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c))),
    ]);
  }
}
