import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../core/constants/app_theme.dart';
import '../core/services/preferences_service.dart';
import '../models/saving_goal_model.dart';

// ---------- icon + colour (stored in SavingGoal.iconName as "key|colourIndex") ----------

const goalIcons = <String, IconData>{
  'savings': Icons.savings_outlined,
  'home': Icons.home_outlined,
  'car': Icons.directions_car_outlined,
  'vacation': Icons.beach_access_outlined,
  'education': Icons.school_outlined,
  'emergency': Icons.health_and_safety_outlined,
  'phone': Icons.smartphone_outlined,
  'wedding': Icons.favorite_border,
  'gift': Icons.card_giftcard,
  'laptop': Icons.laptop_mac,
  'business': Icons.work_outline,
  'retirement': Icons.elderly,
};

const goalColors = <Color>[
  AppTheme.indigo,
  AppTheme.secondaryColor,
  AppTheme.foodColor,
  AppTheme.entertainmentColor,
  AppTheme.healthcareColor,
  AppTheme.housingColor,
  AppTheme.errorColor,
  Color(0xFF2B7BE4),
];

class GoalStyle {
  final String key;
  final int color;
  const GoalStyle(this.key, this.color);

  IconData get icon => goalIcons[key] ?? Icons.savings_outlined;
  Color get tint => goalColors[color];
  String encode() => '$key|$color';

  /// Tolerates old values ("home") and junk.
  factory GoalStyle.parse(String? raw) {
    final p = (raw ?? '').split('|');
    final key = goalIcons.containsKey(p.first) ? p.first : 'savings';
    final c = p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0;
    return GoalStyle(key, c >= 0 && c < goalColors.length ? c : 0);
  }
}

// ---------- maths ----------

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

int daysLeft(SavingGoal g, [DateTime? now]) => dayOf(g.targetDate).difference(dayOf(now ?? DateTime.now())).inDays;

double progressOf(SavingGoal g) => g.targetAmount <= 0 ? 0 : (g.currentAmount / g.targetAmount).clamp(0.0, 1.0);

double remainingOf(SavingGoal g) => math.max(0, g.targetAmount - g.currentAmount);

/// Amount to save per month to hit [target] by [date]; a deadline under a month away means "all of it now".
double monthlyNeeded(double target, double saved, DateTime date, [DateTime? now]) {
  final left = math.max(0.0, target - saved);
  final days = dayOf(date).difference(dayOf(now ?? DateTime.now())).inDays;
  if (days <= 0) return left;
  return left / math.max(1.0, days / 30.44);
}

enum GoalPace { done, overdue, onTrack, behind }

GoalPace paceOf(SavingGoal g, [DateTime? now]) {
  if (g.isAchieved) return GoalPace.done;
  final n = now ?? DateTime.now();
  if (daysLeft(g, n) < 0) return GoalPace.overdue;
  final total = g.targetDate.difference(g.createdAt).inHours;
  final expected = total <= 0 ? 1.0 : (n.difference(g.createdAt).inHours / total).clamp(0.0, 1.0);
  return progressOf(g) + 0.1 >= expected ? GoalPace.onTrack : GoalPace.behind;
}

String daysLeftLabel(SavingGoal g) {
  final d = daysLeft(g);
  if (d < 0) return 'Ended ${-d} ${-d == 1 ? 'day' : 'days'} ago';
  if (d == 0) return 'Due today';
  return '$d ${d == 1 ? 'day' : 'days'} left';
}

/// Returns an error message or null. [others] are the other goals' names (duplicate check is a warning, not here).
String? validateGoalName(String raw) {
  final n = raw.trim();
  if (n.isEmpty) return 'Give your goal a name.';
  if (n.length > 40) return 'Keep the name under 40 characters.';
  return null;
}

const maxGoalAmount = 999999999.0;

String? validateGoalAmounts({required double target, required double start}) {
  if (target <= 0) return 'Enter a target above 0.';
  if (target > maxGoalAmount) return 'That target is too large. Enter a smaller amount.';
  if (start < 0) return 'Starting amount cannot be negative.';
  if (start > target) return 'Starting amount cannot be more than the target.';
  return null;
}

String? validateGoalDate(DateTime? d, [DateTime? now]) {
  if (d == null) return 'Pick a target date.';
  if (!dayOf(d).isAfter(dayOf(now ?? DateTime.now()))) return 'Pick a date in the future.';
  return null;
}

// ---------- widgets ----------

Color paceColor(BuildContext c, GoalPace p) => switch (p) {
      GoalPace.done || GoalPace.onTrack => AppTheme.money(c, income: true),
      GoalPace.overdue || GoalPace.behind => AppTheme.money(c, income: false),
    };

String paceLabel(GoalPace p) => switch (p) {
      GoalPace.done => 'Reached',
      GoalPace.onTrack => 'On track',
      GoalPace.behind => 'Behind',
      GoalPace.overdue => 'Overdue',
    };

class PaceChip extends StatelessWidget {
  final GoalPace pace;
  const PaceChip(this.pace, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = paceColor(context, pace);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.withOpacity(0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(paceLabel(pace), style: TextStyle(color: c, fontSize: 11.5, fontWeight: FontWeight.w700)),
    );
  }
}

/// Circular progress with [child] in the middle.
class ProgressRing extends StatelessWidget {
  final double value;
  final Color color;
  final double size;
  final double stroke;
  final Color? trackColor;
  final Widget? child;
  const ProgressRing({super.key, required this.value, required this.color, this.size = 56, this.stroke = 6, this.trackColor, this.child});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(value.clamp(0.0, 1.0), color, trackColor ?? AppTheme.track(context), stroke),
          child: Center(child: child),
        ),
      );
}

class _RingPainter extends CustomPainter {
  final double v;
  final Color color, track;
  final double stroke;
  _RingPainter(this.v, this.color, this.track, this.stroke);

  @override
  void paint(Canvas canvas, Size s) {
    final rect = Offset(stroke / 2, stroke / 2) & Size(s.width - stroke, s.height - stroke);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, math.pi * 2, false, p..color = track);
    if (v > 0) canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * v, false, p..color = color);
  }

  @override
  bool shouldRepaint(covariant _RingPainter o) => o.v != v || o.color != color || o.track != track;
}

/// Round translucent button for gradient headers.
class HeaderButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const HeaderButton({super.key, required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: Colors.white.withOpacity(0.18), shape: BoxShape.circle),
            child: Icon(icon, color: Colors.white, size: 24),
          ),
        ),
      );
}

class GoalChip extends StatelessWidget {
  final String label;
  final bool on;
  final IconData? icon;
  final VoidCallback onTap;
  const GoalChip({super.key, required this.label, required this.on, required this.onTap, this.icon});

  @override
  Widget build(BuildContext context) {
    final dark = AppTheme.isDark(context);
    return Semantics(
      button: true,
      selected: on,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: on ? AppTheme.indigo.withOpacity(dark ? 0.25 : 0.1) : AppTheme.card(context),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: on ? AppTheme.indigo : AppTheme.rule(context), width: on ? 1.8 : 1),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 16), const SizedBox(width: 6)],
            Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
          ]),
        ),
      ),
    );
  }
}

/// Bottom sheet to enter an amount with quick chips. Returns the amount, or null if dismissed.
/// [max] (e.g. what is saved, for withdrawals) blocks bigger amounts.
Future<double?> showAmountSheet(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  required List<double> quick,
  double? max,
}) =>
    showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AmountSheet(title: title, confirmLabel: confirmLabel, quick: quick, max: max),
    );

class _AmountSheet extends StatefulWidget {
  final String title, confirmLabel;
  final List<double> quick;
  final double? max;
  const _AmountSheet({required this.title, required this.confirmLabel, required this.quick, this.max});

  @override
  State<_AmountSheet> createState() => _AmountSheetState();
}

class _AmountSheetState extends State<_AmountSheet> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  double get _v => double.tryParse(_c.text.replaceAll(',', '')) ?? 0;

  String? _error(PreferencesService prefs) {
    if (_c.text.isEmpty) return null;
    if (_v <= 0) return 'Enter an amount above 0.';
    if (_v > maxGoalAmount) return 'That amount is too large.';
    if (widget.max != null && _v > widget.max!) return 'You only have ${prefs.formatMoney(widget.max!)} saved here.';
    return null;
  }

  void _set(double v) => setState(() {
        _c.text = v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
        _c.selection = TextSelection.collapsed(offset: _c.text.length);
      });

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final err = _error(prefs);
    final ok = _v > 0 && err == null;
    final quick = widget.quick.where((q) => widget.max == null || q <= widget.max!).toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 14),
          TextField(
            controller: _c,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,9}(\.\d{0,2})?'))],
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => ok ? Navigator.of(context).pop(_v) : null,
            style: AppTheme.amount(context, size: 26),
            decoration: InputDecoration(hintText: '0', errorText: err, prefixText: prefs.formatMoney(0).replaceAll(RegExp(r'[0-9.,]'), '')),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final q in quick) GoalChip(label: widget.max != null && q == widget.max ? 'All' : '+${prefs.formatMoney(q)}', on: false, onTap: () => _set(q + (widget.max == null ? _v : 0))),
            if (widget.max != null && widget.max! > 0 && !quick.contains(widget.max)) GoalChip(label: 'All', on: false, onTap: () => _set(widget.max!)),
          ]),
          const SizedBox(height: 16),
          SizedBox(width: double.infinity, child: ElevatedButton(onPressed: ok ? () => Navigator.of(context).pop(_v) : null, child: Text(widget.confirmLabel))),
        ]),
      ),
    );
  }
}

/// Returned by the details screen when the goal was deleted, so the list can offer Undo.
class GoalDeleted {
  final SavingGoal goal;
  const GoalDeleted(this.goal);
}
