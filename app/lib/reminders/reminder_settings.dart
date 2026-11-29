import 'package:flutter/services.dart';

import '../sync/api.dart';

class ReminderSettings {
  static const _channel = MethodChannel('daynote/push');

  void listen(void Function(String)? handler) {
    _channel.setMethodCallHandler(
      handler == null
          ? null
          : (call) async {
              handler(call.method);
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
}
