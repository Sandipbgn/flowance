import 'package:flutter/material.dart';
import '../core/constants/app_theme.dart';

// ---- pure logic (unit tested) ----

DateTime dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// [d] never later than [today] (no future dates).
DateTime clampToToday(DateTime d, DateTime today) => dayOnly(d).isAfter(dayOnly(today)) ? dayOnly(today) : dayOnly(d);

/// Moves a (year, month) pair by [delta] months.
(int, int) shiftMonth(int year, int month, int delta) {
  final i = year * 12 + (month - 1) + delta;
  return (i ~/ 12, i % 12 + 1);
}

/// True when the month after (year, month) still starts on or before [today].
bool canGoNext(int year, int month, DateTime today) {
  final (y, m) = shiftMonth(year, month, 1);
  return !DateTime(y, m).isAfter(today);
}

/// Cells of a Sunday-first month grid: `null` pads the first week, then every day of the month.
List<DateTime?> monthCells(int year, int month) {
  final first = DateTime(year, month);
  final days = DateTime(year, month + 1, 0).day;
  return [for (var i = 0; i < first.weekday % 7; i++) null, for (var d = 1; d <= days; d++) DateTime(year, month, d)];
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
String _short(int m) => monthNames[m - 1].substring(0, 3);

/// 'Sat, 23 Nov 2024'. [monthFirst] (the MM/DD/YYYY preference) gives 'Sat, Nov 23, 2024'.
String formatLongDate(DateTime d, {bool monthFirst = false}) =>
    monthFirst ? '${_weekdays[d.weekday - 1]}, ${_short(d.month)} ${d.day}, ${d.year}' : '${_weekdays[d.weekday - 1]}, ${d.day} ${_short(d.month)} ${d.year}';

/// 'Today', 'Yesterday', '12 days ago' (or 'In 2 days' for a date after today).
String relativeDay(DateTime d, DateTime today) {
  final k = DateTime.utc(today.year, today.month, today.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays; // whole days, DST-proof
  if (k == 0) return 'Today';
  if (k == 1) return 'Yesterday';
  return k > 0 ? '$k days ago' : 'In ${-k} day${k == -1 ? '' : 's'}';
}

// ---- UI ----

/// Bottom sheet date picker: Today / Yesterday, a month grid with previous/next month, and a month/year jump.
/// Returns the chosen day (never after today), or null when dismissed.
Future<DateTime?> showDateSheet(BuildContext context, {required DateTime initial, DateTime? today, DateTime? earliest}) {
  final t = dayOnly(today ?? DateTime.now());
  return showModalBottomSheet<DateTime>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: AppTheme.card(context),
    builder: (_) => DateSheet(initial: clampToToday(initial, t), today: t, earliest: earliest ?? DateTime(2000)),
  );
}

class DateSheet extends StatefulWidget {
  final DateTime initial, today, earliest;
  const DateSheet({super.key, required this.initial, required this.today, required this.earliest});

  @override
  State<DateSheet> createState() => _DateSheetState();
}

class _DateSheetState extends State<DateSheet> {
  late int _y = widget.initial.year, _m = widget.initial.month;
  bool _jump = false;

  bool get _canPrev => !DateTime(_y, _m).isBefore(DateTime(widget.earliest.year, widget.earliest.month + 1));
  bool get _canNext => canGoNext(_y, _m, widget.today);

  void _go(int delta) {
    final (y, m) = shiftMonth(_y, _m, delta);
    setState(() {
      _y = y;
      _m = m;
    });
  }
  void _pick(DateTime d) => Navigator.of(context).pop(d);

  Widget _arrow(IconData icon, String label, VoidCallback? onTap, Key key) =>
      IconButton(key: key, tooltip: label, icon: Icon(icon), onPressed: onTap);

  Widget _shortcut(String label, DateTime d, Key key) {
    final on = dayOnly(widget.initial) == d;
    return ChoiceChip(key: key, label: Text(label), selected: on, selectedColor: AppTheme.indigo, labelStyle: TextStyle(color: on ? Colors.white : null, fontWeight: FontWeight.w600), checkmarkColor: Colors.white, onSelected: (_) => _pick(d));
  }

  Widget _grid(BuildContext context) {
    final cells = monthCells(_y, _m);
    final sub = AppTheme.sub(context);
    return Column(children: [
      Row(children: [
        for (final w in const ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
          Expanded(child: Center(child: Text(w, style: TextStyle(color: sub, fontWeight: FontWeight.w700, fontSize: 12)))),
      ]),
      const SizedBox(height: 4),
      GridView.count(
        crossAxisCount: 7,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        childAspectRatio: 1.15,
        children: [
          for (final d in cells)
            if (d == null)
              const SizedBox.shrink()
            else
              _Day(
                key: ValueKey('day_${d.day}'),
                day: d,
                selected: dayOnly(widget.initial) == d,
                today: d == widget.today,
                enabled: !d.isAfter(widget.today) && !d.isBefore(widget.earliest),
                onTap: () => _pick(d),
              ),
        ],
      ),
    ]);
  }

  Widget _jumpView(BuildContext context) {
    final maxM = _y == widget.today.year ? widget.today.month : 12;
    return Column(children: [
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        _arrow(Icons.chevron_left, 'Previous year', _y > widget.earliest.year ? () => setState(() => _y--) : null, const ValueKey('year_prev')),
        SizedBox(width: 90, child: Center(child: Text('$_y', style: Theme.of(context).textTheme.titleLarge))),
        _arrow(Icons.chevron_right, 'Next year', _y < widget.today.year ? () => setState(() => _y++) : null, const ValueKey('year_next')),
      ]),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (var m = 1; m <= 12; m++)
          ChoiceChip(
            key: ValueKey('month_$m'),
            label: SizedBox(width: 44, child: Text(_short(m), textAlign: TextAlign.center)),
            selected: m == _m,
            selectedColor: AppTheme.indigo,
            labelStyle: TextStyle(color: m == _m ? Colors.white : null),
            onSelected: m > maxM ? null : (_) => setState(() {
                  _m = m;
                  _jump = false;
                }),
          ),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final today = widget.today;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _shortcut('Today', today, const ValueKey('date_today')),
          const SizedBox(width: 8),
          _shortcut('Yesterday', today.subtract(const Duration(days: 1)), const ValueKey('date_yesterday')),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          _arrow(Icons.chevron_left, 'Previous month', _jump || !_canPrev ? null : () => _go(-1), const ValueKey('month_prev')),
          Expanded(
            child: TextButton.icon(
              key: const ValueKey('month_title'),
              onPressed: () => setState(() => _jump = !_jump),
              icon: Icon(_jump ? Icons.expand_less : Icons.expand_more),
              iconAlignment: IconAlignment.end,
              label: Text(_jump ? 'Pick month and year' : '${monthNames[_m - 1]} $_y', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
          _arrow(Icons.chevron_right, 'Next month', _jump || !_canNext ? null : () => _go(1), const ValueKey('month_next')),
        ]),
        _jump ? _jumpView(context) : _grid(context),
      ]),
    );
  }
}

class _Day extends StatelessWidget {
  final DateTime day;
  final bool selected, today, enabled;
  final VoidCallback onTap;
  const _Day({super.key, required this.day, required this.selected, required this.today, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = selected ? Colors.white : (enabled ? null : AppTheme.sub(context).withOpacity(0.5));
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: formatLongDate(day),
      excludeSemantics: true,
      child: InkWell(
        onTap: enabled ? onTap : null,
        customBorder: const CircleBorder(),
        child: Container(
          margin: const EdgeInsets.all(2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? AppTheme.indigo : null,
            border: today && !selected ? Border.all(color: AppTheme.indigo, width: 1.5) : null,
          ),
          child: Text('${day.day}', style: TextStyle(fontWeight: selected || today ? FontWeight.w800 : FontWeight.w500, color: color)),
        ),
      ),
    );
  }
}
