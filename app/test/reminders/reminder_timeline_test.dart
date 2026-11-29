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
      expect(find.textContaining('16:12'), findsOneWidget);

      await tester.drag(
        find.byKey(const Key('timeline-swipe')),
        const Offset(-330, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('timeline-plan-late')), findsNothing);
      expect(find.byKey(const Key('timeline-done-late')), findsOneWidget);
      expect(find.text('16:12'), findsOneWidget);
    },
  );

  testWidgets('zooms out to a week and opens a selected day for review', (
    tester,
  ) async {
    await showTimeline(tester, monday, [late]);
    await tester.tap(find.byTooltip('查看一周'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('week-day-2026-12-01')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timeline-done-late')), findsOneWidget);
    await tester.tap(find.text('回顾这一天'));
    await tester.pumpAndSettle();
    expect(find.text('已完成 1 项'), findsOneWidget);
  });
}

Future<void> showTimeline(
  WidgetTester tester,
  DateTime initialDay,
  List<Memo> memos,
) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: ReminderTimeline(memos: memos, initialDay: initialDay),
    ),
  ),
);
