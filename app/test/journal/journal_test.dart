import 'dart:io';

import 'package:daynote/journal/journal_page.dart';
import 'package:daynote/sync/api.dart';
import 'package:daynote/sync/offline_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'daily reminder preference and one reminder per day survive reopening',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'daynote-journal-reminder-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/journal.sqlite';
      final store = JournalStore(path);
      expect(store.journalReminder.enabled, isFalse);
      expect(store.claimJournalReminder('2026-12-07'), isFalse);
      const preference = (enabled: true, minutes: 20 * 60 + 15);
      store.setJournalReminder(preference);
      store.save('2026-12-07', '写完了', finished: true);
      expect(store.claimJournalReminder('2026-12-07'), isFalse);
      store.save('2026-12-08', '草稿', finished: false);
      expect(store.claimJournalReminder('2026-12-08'), isTrue);
      store.close();

      final reopened = JournalStore(path);
      addTearDown(reopened.close);
      expect(reopened.journalReminder, preference);
      expect(reopened.claimJournalReminder('2026-12-08'), isFalse);
      expect(reopened.claimJournalReminder('2026-12-09'), isTrue);
    },
  );
  testWidgets('the daily checklist toggles the underlying reminder', (
    tester,
  ) async {
    final store = JournalStore.memory();
    final today = DateUtils.dateOnly(DateTime.now());
    var memo = Memo('same-record', 1, '交作业', today, 'UTC');
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return JournalPage(
              store: store,
              reminders: [
                memo,
                Memo(
                  'other-day',
                  1,
                  '明天交作业',
                  today.add(const Duration(days: 1)),
                  'UTC',
                ),
                const Memo('unscheduled', 1, '暂未安排', null, 'UTC'),
              ],
              onToggleReminder: (item, complete) {
                expect(item.id, 'same-record');
                setState(
                  () => memo = Memo(
                    item.id,
                    2,
                    item.title,
                    item.dueAt,
                    item.timeZone,
                    status: complete ? 'completed' : 'active',
                  ),
                );
              },
            );
          },
        ),
      ),
    );
    final tile = find.widgetWithText(CheckboxListTile, '交作业');
    expect(tester.widget<CheckboxListTile>(tile).value, isFalse);
    expect(find.text('明天交作业'), findsNothing);
    expect(find.text('暂未安排'), findsNothing);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(tile).value, isTrue);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(tile).value, isFalse);
  });

  testWidgets('the offline editor saves the text and can mark it finished', (
    tester,
  ) async {
    final store = JournalStore.memory();
    final day = DateUtils.dateOnly(DateTime.now())
        .toIso8601String()
        .split('T')
        .first;
    await tester.pumpWidget(MaterialApp(home: JournalPage(store: store)));
    await tester.enterText(find.widgetWithText(TextField, '日记正文'), '今天完成了报告。');
    await tester.pump();
    expect(find.text('保存草稿'), findsNothing);
    expect(store.entry(day)?.text, '今天完成了报告。');
    expect(store.entry(day)?.finished, false);
    await tester.tap(find.text('写完了'));
    await tester.pump();
    expect(store.entry(day)?.finished, true);
  });

  testWidgets('a reminder opens today and restores its draft', (tester) async {
    final store = JournalStore.memory();
    final today = DateTime.now();
    final otherDay = DateTime(today.year, today.month, today.day - 1);
    store.save(
      today.toIso8601String().split('T').first,
      '今天的草稿',
      finished: false,
    );
    store.save(
      otherDay.toIso8601String().split('T').first,
      '昨天的日记',
      finished: true,
    );
    Widget page(int request) => MaterialApp(
      home: JournalPage(store: store, openTodayRequest: request),
    );
    final editor = find.widgetWithText(TextField, '日记正文');
    await tester.pumpWidget(page(0));
    await tester.tap(find.byIcon(Icons.calendar_today_outlined));
    await tester.pumpAndSettle();
    if (otherDay.month != today.month) {
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('${otherDay.day}'));
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(editor).controller?.text, '昨天的日记');
    await tester.pumpWidget(page(1));
    expect(tester.widget<TextField>(editor).controller?.text, '今天的草稿');
  });

  test('offline drafts and their pending upload survive reopening', () async {
    final directory = await Directory.systemTemp.createTemp('daynote-journal-');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/journal.sqlite';
    final original = JournalStore(path);
    original.save('2026-11-29', '第一段\n第二段', finished: false);
    final operation = original.pending.single['operation_id'];
    original.close();

    final reopened = JournalStore(path);
    addTearDown(reopened.close);
    expect(reopened.entry('2026-11-29')?.text, '第一段\n第二段');
    expect(reopened.pending.single['operation_id'], operation);
  });

  test('a conflict preserves both versions until the user selects one', () {
    final store = JournalStore.memory();
    addTearDown(store.close);
    const day = '2026-11-29';
    store.save(day, '本机版本', finished: false);
    final operation = store.pending.single;
    final remote = <String, Object?>{
      'record_id': operation['record_id'],
      'kind': 'journal',
      'version': 1,
      'deleted': false,
      'payload': {'date': day, 'text': '另一台设备的版本', 'status': 'draft'},
    };
    store.applyPage(
      cursor: 6,
      changes: [remote],
      results: [
        {
          'operation_id': operation['operation_id'],
          'status': 'conflict',
          'record': remote,
        },
      ],
    );

    expect(store.entry(day)?.text, '本机版本');
    expect(store.entry(day)?.other?.text, '另一台设备的版本');
    expect(store.pending, isEmpty);
    expect(store.cursor, 6);

    store.resolve(day, keepLocal: true);
    expect(store.pending.single['base_version'], 1);
    expect(store.pending.single['payload'], {
      'date': day,
      'text': '本机版本',
      'status': 'draft',
    });
  });
}
