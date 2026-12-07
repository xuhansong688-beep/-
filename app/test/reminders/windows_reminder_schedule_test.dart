import 'package:daynote/reminders/windows_reminder_schedule.dart';
import 'package:daynote/sync/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('reschedules edits and ignores completed or cancelled memos', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 7, 11);
    final first = now.add(const Duration(seconds: 10));
    final moved = now.add(const Duration(seconds: 20));
    final shown = <String>[];
    final dismissed = <String>[];
    final schedule = WindowsReminderSchedule(
      clock: () => now,
      show: shown.add,
      dismiss: dismissed.add,
    );
    Memo memo(String id, DateTime? due, [String status = 'active']) =>
        Memo(id, 1, id, due, 'UTC', status: status);
    schedule.update([memo('report', first)]);
    schedule.update([
      memo('report', moved),
      memo('done', first, 'completed'),
      memo('cancelled', first, 'cancelled'),
      memo('no-date', null),
      memo('old', now.subtract(const Duration(minutes: 1))),
    ]);
    now = first;
    await tester.pump(const Duration(seconds: 10));
    expect(shown, isEmpty);
    now = moved;
    await tester.pump(const Duration(seconds: 10));
    expect(shown, ['report']);
    schedule.update([memo('report', moved)]);
    schedule.update([memo('report', moved, 'completed')]);
    schedule.update([memo('report', moved)]);
    expect(shown, ['report']);
    expect(dismissed, ['report']);
    schedule.dispose();
  });

  testWidgets(
    'shows recent due items after a brief sleep and skips stale ones',
    (tester) async {
      var now = DateTime.utc(2026, 12, 7, 11);
      final shown = <String>[];
      final schedule = WindowsReminderSchedule(
        clock: () => now,
        show: shown.add,
        dismiss: (_) {},
      );
      schedule.update([
        Memo('stale', 1, 'stale', now.add(const Duration(seconds: 1)), 'UTC'),
        Memo('recent', 1, 'recent', now.add(const Duration(minutes: 3)), 'UTC'),
      ]);
      now = now.add(const Duration(minutes: 11));
      await tester.pump(const Duration(seconds: 1));
      expect(shown, ['recent']);
      schedule.dispose();
    },
  );
}
