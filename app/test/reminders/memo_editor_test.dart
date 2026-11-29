import 'package:daynote/reminders/memo_page.dart';
import 'package:daynote/sync/api.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'adding from a selected timeline day prefills the reminder date',
    (tester) async {
      final requested = DateTime(2027, 1, 3);
      MemoDraft? saved;
      await openEditor(
        tester,
        null,
        (draft) => saved = draft,
        suggestedDate: requested,
      );
      await tester.enterText(find.widgetWithText(TextField, '要记住的事'), '交报告');
      wheel(tester, 'memo-reminder-hour').jumpToItem(15);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(saved?.dueAt, DateTime(2027, 1, 3, 15));
    },
  );

  testWidgets('edits the exact minute without changing the date', (
    tester,
  ) async {
    MemoDraft? saved;
    final initialDate = DateTime(2026, 11, 30, 9, 5);
    await openEditor(tester, Memo('memo', 1, '交作业', initialDate, 'UTC'), (
      draft,
    ) {
      saved = draft;
    });

    final hours = wheel(tester, 'memo-reminder-hour');
    final minutes = wheel(tester, 'memo-reminder-minute');
    expect(hours.selectedItem, 9);
    expect(minutes.selectedItem, 5);
    hours.jumpToItem(14);
    minutes.jumpToItem(37);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(saved?.dueAt, DateTime(2026, 11, 30, 14, 37));
  });

  testWidgets('a new memo can be saved after picking its date and time', (
    tester,
  ) async {
    final today = DateTime.now();
    MemoDraft? saved;
    await openEditor(tester, null, (draft) => saved = draft);
    await tester.enterText(find.widgetWithText(TextField, '要记住的事'), '提交报告');
    await tester.tap(find.text('选择提醒日期'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
          .onPressed,
      isNotNull,
    );
    wheel(tester, 'memo-reminder-hour').jumpToItem(16);
    wheel(tester, 'memo-reminder-minute').jumpToItem(41);
    await tester.pumpAndSettle();
    final minuteWheel = find.byKey(const Key('memo-reminder-minute'));
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(minuteWheel),
        scrollDelta: Offset(
          0,
          tester.widget<ListWheelScrollView>(minuteWheel).itemExtent,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(wheel(tester, 'memo-reminder-minute').selectedItem, 42);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(saved?.title, '提交报告');
    expect(saved?.dueAt, DateTime(today.year, today.month, today.day, 16, 42));
  });

  testWidgets('clearing the schedule keeps the memo as an unscheduled note', (
    tester,
  ) async {
    MemoDraft? saved;
    await openEditor(
      tester,
      Memo('memo', 1, '交作业', DateTime(2026, 11, 30, 9, 5), 'UTC'),
      (draft) {
        saved = draft;
      },
    );

    await tester.tap(find.text('清除提醒'));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(saved?.title, '交作业');
    expect(saved?.dueAt, isNull);
  });
}

FixedExtentScrollController wheel(WidgetTester tester, String key) =>
    tester.widget<ListWheelScrollView>(find.byKey(Key(key))).controller!
        as FixedExtentScrollController;

Future<void> openEditor(
  WidgetTester tester,
  Memo? memo,
  ValueChanged<MemoDraft?> onSaved, {
  DateTime? suggestedDate,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => onSaved(
              await showDialog<MemoDraft>(
                context: context,
                builder: (_) => MemoEditor(memo, suggestedDate: suggestedDate),
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}
