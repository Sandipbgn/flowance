import 'package:flowance/core/constants/app_theme.dart';
import 'package:flowance/widgets/date_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('date logic', () {
    test('formatLongDate', () {
      expect(formatLongDate(DateTime(2024, 11, 23)), 'Sat, 23 Nov 2024');
      expect(formatLongDate(DateTime(2024, 11, 23), monthFirst: true), 'Sat, Nov 23, 2024');
      expect(formatLongDate(DateTime(2025, 1, 5)), 'Sun, 5 Jan 2025');
    });
    test('shiftMonth wraps years both ways', () {
      expect(shiftMonth(2024, 12, 1), (2025, 1));
      expect(shiftMonth(2024, 1, -1), (2023, 12));
      expect(shiftMonth(2024, 3, -15), (2022, 12));
    });
    test('no future: next month only while it starts on or before today', () {
      final today = DateTime(2024, 11, 23);
      expect(canGoNext(2024, 10, today), isTrue);
      expect(canGoNext(2024, 11, today), isFalse);
      expect(canGoNext(2024, 12, today), isFalse);
      expect(clampToToday(DateTime(2030, 1, 1, 14), today), today);
      expect(clampToToday(DateTime(2024, 5, 2, 14), today), DateTime(2024, 5, 2));
    });
    test('monthCells is Sunday-first and covers every day', () {
      final nov = monthCells(2024, 11); // 1 Nov 2024 is a Friday
      expect(nov.take(5).every((c) => c == null), isTrue);
      expect(nov[5], DateTime(2024, 11, 1));
      expect(nov.whereType<DateTime>().length, 30);
      final sep = monthCells(2024, 9); // 1 Sep 2024 is a Sunday: no padding
      expect(sep.first, DateTime(2024, 9, 1));
      expect(monthCells(2024, 2).whereType<DateTime>().length, 29); // leap year
    });
    test('relativeDay', () {
      final t = DateTime(2024, 3, 31);
      expect(relativeDay(t, t), 'Today');
      expect(relativeDay(DateTime(2024, 3, 30), t), 'Yesterday');
      expect(relativeDay(DateTime(2024, 3, 10), t), '21 days ago');
      expect(relativeDay(DateTime(2024, 3, 1), DateTime(2024, 4, 1)), '31 days ago');
    });
  });

  group('date sheet', () {
    final today = DateTime(2024, 11, 23);
    Future<ValueNotifier<DateTime?>> open(WidgetTester t, {DateTime? initial}) async {
      final result = ValueNotifier<DateTime?>(null);
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(onPressed: () async => result.value = await showDateSheet(c, initial: initial ?? today, today: today), child: const Text('open')),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      return result;
    }

    testWidgets('picks a day in the current month; future days are disabled; next month is disabled', (t) async {
      final r = await open(t);
      expect(find.text('November 2024'), findsOneWidget);
      expect(t.widget<IconButton>(find.byKey(const ValueKey('month_next'))).onPressed, isNull);
      await t.tap(find.byKey(const ValueKey('day_28')), warnIfMissed: false); // future
      await t.pumpAndSettle();
      expect(r.value, isNull);
      await t.tap(find.byKey(const ValueKey('day_5')));
      await t.pumpAndSettle();
      expect(r.value, DateTime(2024, 11, 5));
    });

    testWidgets('previous month arrow, then a day', (t) async {
      final r = await open(t);
      await t.tap(find.byKey(const ValueKey('month_prev')));
      await t.pumpAndSettle();
      expect(find.text('October 2024'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('day_31')));
      await t.pumpAndSettle();
      expect(r.value, DateTime(2024, 10, 31));
    });

    testWidgets('quick jump to a month of another year without scrolling', (t) async {
      final r = await open(t);
      await t.tap(find.byKey(const ValueKey('month_title')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('year_prev')));
      await t.tap(find.byKey(const ValueKey('year_prev')));
      await t.pump();
      expect(find.text('2022'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('month_3')));
      await t.pumpAndSettle();
      expect(find.text('March 2022'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('day_15')));
      await t.pumpAndSettle();
      expect(r.value, DateTime(2022, 3, 15));
    });

    testWidgets('future months of this year are disabled in the jump view; Yesterday shortcut', (t) async {
      final r = await open(t);
      await t.tap(find.byKey(const ValueKey('month_title')));
      await t.pumpAndSettle();
      expect(t.widget<ChoiceChip>(find.byKey(const ValueKey('month_12'))).onSelected, isNull);
      expect(t.widget<IconButton>(find.byKey(const ValueKey('year_next'))).onPressed, isNull);
      await t.tap(find.byKey(const ValueKey('month_title'))); // back
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('date_yesterday')));
      await t.pumpAndSettle();
      expect(r.value, DateTime(2024, 11, 22));
    });
  });
}
