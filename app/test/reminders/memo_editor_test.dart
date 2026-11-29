import 'package:daynote/reminders/memo_page.dart';
import 'package:daynote/sync/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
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

    final time = find.byKey(const Key('memo-reminder-time'));
    expect(time, findsOneWidget);
    expect(tester.widget<TextField>(time).controller!.text, '09:05');

    await tester.enterText(time, '24:00');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
          .onPressed,
      isNull,
    );

    await tester.enterText(time, '14:37');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(saved?.dueAt, DateTime(2026, 11, 30, 14, 37));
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

Future<void> openEditor(
  WidgetTester tester,
  Memo memo,
  ValueChanged<MemoDraft?> onSaved,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => onSaved(
              await showDialog<MemoDraft>(
                context: context,
                builder: (_) => MemoEditor(memo),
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
