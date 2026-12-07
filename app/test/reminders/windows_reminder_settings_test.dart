import 'package:daynote/reminders/reminder_settings.dart';
import 'package:daynote/sync/api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sends only active memos with precise times to Windows', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('daynote/windows-reminders');
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    const settings = ReminderSettings(windows: true);
    final time = DateTime.parse('2026-12-07T19:35:00+01:00');
    await settings.updateMemoSchedule([
      Memo('active', 1, 'title', time, 'Europe/Paris'),
      const Memo('no-time', 1, 'title', null, 'UTC'),
      Memo('completed', 2, 'title', time, 'UTC', status: 'completed'),
      Memo('cancelled', 2, 'title', time, 'UTC', status: 'cancelled'),
    ]);
    await settings.testMemoNotification();
    await settings.setJournalReminder(21 * 60);
    await settings.showJournalReminder('2026-12-07');
    await settings.setJournalReminder(null);
    await settings.clearMemos();

    expect(calls.map((call) => call.method), [
      'setMemoSchedule',
      'testMemoNotification',
      'setJournalReminder',
      'showJournalReminder',
      'setJournalReminder',
      'clearMemos',
    ]);
    expect(calls.first.arguments, {'active': time.millisecondsSinceEpoch});
    expect(calls[2].arguments, 21 * 60);
    expect(calls[3].arguments, '2026-12-07');
    expect(calls[4].arguments, isNull);
  });
}
