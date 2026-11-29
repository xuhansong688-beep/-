import 'package:daynote/reminders/reminder_timeline.dart';
import 'package:daynote/sync/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final monday = DateTime(2026, 11, 30);
  final late = Memo(
    'late',
    2,
    '交报告',
    DateTime(2026, 11, 30, 14),
    'UTC',
    status: 'completed',
    completedAt: DateTime(2026, 12, 1, 16, 12),
  );
  final sameDay = Memo(
    'today',
    2,
    '开会',
    DateTime(2026, 11, 30, 8),
    'UTC',
    status: 'completed',
    completedAt: DateTime(2026, 11, 30, 10),
  );
  final active = Memo('active', 1, '上课', DateTime(2026, 11, 30, 9), 'UTC');

  testWidgets(
    'orders same-day completion by actual time and keeps cross-day plan',
    (tester) async {
      await showTimeline(tester, monday, [late, sameDay, active]);
      final scheduled = find.byKey(const Key('timeline-plan-active'));
      final completed = find.byKey(const Key('timeline-done-today'));
      expect(
        tester.getTopLeft(scheduled).dy,
        lessThan(tester.getTopLeft(completed).dy),
      );
      expect(find.byKey(const Key('timeline-plan-late')), findsOneWidget);
      expect(find.byKey(const Key('timeline-done-late')), findsNothing);
      expect(find.text('计划 14:00 · 完成 12月1日 16:12'), findsOneWidget);
      expect(find.text('计划 08:00 · 完成 10:00'), findsOneWidget);
      final tick = find.byKey(const Key('timeline-hour-09'));
      final anchor = find.byKey(const Key('timeline-plan-active-anchor'));
      expect(
        tester.getCenter(anchor).dy,
        closeTo(tester.getCenter(tick).dy, 1),
      );

      await tester.drag(
        find.byKey(const Key('timeline-swipe')),
        const Offset(-330, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('timeline-plan-late')), findsNothing);
      expect(find.byKey(const Key('timeline-done-late')), findsOneWidget);
      expect(find.text('计划 11月30日 14:00 · 完成 16:12'), findsOneWidget);
    },
  );

  testWidgets(
    'shows reminder names and completion in weekly timeline previews',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await showTimeline(tester, monday, [late]);
      await tester.tap(find.byTooltip('查看一周'));
      await tester.pumpAndSettle();
      final tuesday = find.byKey(const Key('week-day-2026-12-01'));
      expect(
        tester.widget<OutlinedButton>(tuesday).style?.shape?.resolve({}),
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
      );
      expect(
        find.descendant(of: tuesday, matching: find.text('交报告')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tuesday, matching: find.byIcon(Icons.check_circle)),
        findsOneWidget,
      );
      await tester.tap(tuesday);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('timeline-done-late')), findsOneWidget);
      expect(find.text('回顾这一天'), findsNothing);
    },
  );

  testWidgets('the add button comes after 24:00 and passes the selected day', (
    tester,
  ) async {
    DateTime? requestedDay;
    await showTimeline(
      tester,
      monday,
      [],
      onCreate: (day) => requestedDay = day,
    );
    final add = find.text('新建备忘');
    final end = find.byKey(const Key('timeline-hour-24'));
    await tester.scrollUntilVisible(add, 300);
    expect(tester.getTopLeft(add).dy, greaterThan(tester.getTopLeft(end).dy));
    await tester.tap(add);
    expect(requestedDay, monday);
  });
}

Future<void> showTimeline(
  WidgetTester tester,
  DateTime initialDay,
  List<Memo> memos, {
  ValueChanged<DateTime>? onCreate,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: ReminderTimeline(
        memos: memos,
        initialDay: initialDay,
        onCreate: onCreate,
      ),
    ),
  ),
);
