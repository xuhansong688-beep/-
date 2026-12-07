import 'package:flutter/services.dart';

import '../sync/api.dart';

class ReminderSettings {
  const ReminderSettings({bool windows = false})
    : _channel = windows
          ? const MethodChannel('daynote/windows-reminders')
          : const MethodChannel('daynote/push');

  final MethodChannel _channel;

  void listen(void Function(String, Object?)? handler) {
    _channel.setMethodCallHandler(
      handler == null
          ? null
          : (call) async {
              handler(call.method, call.arguments);
            },
    );
  }

  Future<bool> checkPermission({required bool prompt}) async {
    return await _channel.invokeMethod<bool>(
          prompt ? 'requestPermission' : 'refreshPermission',
        ) ??
        false;
  }

  Future<bool> registerIfReady(DaynoteClient client) async {
    final value = await _channel.invokeMapMethod<String, String>(
      'registration',
    );
    if (value == null) return false;
    await client.registerDevice(
      value['id']!,
      value['token']!,
      value['environment']!,
    );
    return true;
  }

  Future<void> unregister(DaynoteClient client) async {
    final id = await _channel.invokeMethod<String>('deviceID');
    if (id != null) await client.unregisterDevice(id);
  }

  Future<String?> takeOpenedMemo() =>
      _channel.invokeMethod<String>('takeOpenedMemo');

  Future<void> updateMemoSchedule(Iterable<Memo> memos) =>
      _channel.invokeMethod<void>('setMemoSchedule', {
        for (final memo in memos)
          if (memo.status == 'active' && memo.dueAt != null)
            memo.id: memo.dueAt!.millisecondsSinceEpoch,
      });

  Future<void> testMemoNotification() =>
      _channel.invokeMethod<void>('testMemoNotification');

  Future<void> setJournalReminder(int? minutes) =>
      _channel.invokeMethod<void>('setJournalReminder', minutes);

  Future<void> showJournalReminder(String day) =>
      _channel.invokeMethod<void>('showJournalReminder', day);

  Future<void> dismissJournalReminder() =>
      _channel.invokeMethod<void>('dismissJournalReminder');

  Future<void> clearMemos() => _channel.invokeMethod<void>('clearMemos');
}
