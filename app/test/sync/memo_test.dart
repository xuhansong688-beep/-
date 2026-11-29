import 'dart:convert';

import 'package:daynote/sync/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('the signed-in client registers and removes an iPhone', () async {
    final calls = <String>[];
    final transport = MockClient((request) async {
      if (request.url.path == '/v1/session') {
        return http.Response('{"token":"test-token"}', 200);
      }
      calls.add('${request.method} ${request.url.path}');
      expect(request.headers['authorization'], 'Bearer test-token');
      if (request.method == 'PUT') {
        expect(jsonDecode(request.body), {
          'token': 'aabb',
          'environment': 'production',
        });
      }
      return http.Response('', 204);
    });
    final client = DaynoteClient(
      Uri.parse('https://example.test'),
      transport: transport,
    );
    await client.signIn('owner', 'test password');
    await client.registerDevice('phone-id', 'aabb', 'production');
    await client.unregisterDevice('phone-id');
    expect(calls, ['PUT /v1/devices/phone-id', 'DELETE /v1/devices/phone-id']);
  });

  test('a memo is visible after syncing a second client', () async {
    final changes = <Map<String, Object?>>[];
    final transport = MockClient((request) async {
      if (request.url.path == '/v1/session') {
        return http.Response('{"token":"test-token"}', 200);
      }
      expect(request.headers['authorization'], 'Bearer test-token');
      final input = jsonDecode(request.body) as Map<String, dynamic>;
      final operations = input['mutations'] as List<dynamic>;
      final results = <Map<String, Object?>>[];
      for (final operation in operations.cast<Map<String, dynamic>>()) {
        final change = <String, Object?>{
          'record_id': operation['record_id'],
          'kind': 'memo',
          'version': (operation['base_version'] as int) + 1,
          'deleted': false,
          'payload': operation['payload'],
        };
        changes.add(change);
        results.add({'status': 'applied', 'record': change});
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'cursor': changes.length,
            'has_more': false,
            'changes': changes.skip(input['cursor'] as int).toList(),
            'results': results,
          }),
        ),
        200,
      );
    });
    final endpoint = Uri.parse('https://example.test');
    final windows = DaynoteClient(endpoint, transport: transport);
    final iphone = DaynoteClient(endpoint, transport: transport);
    await windows.signIn('owner', 'test password');
    await iphone.signIn('owner', 'test password');

    final due = DateTime.utc(2026, 11, 30, 14, 37);
    await windows.saveMemo(title: '交作业', timeZone: 'Europe/Paris', dueAt: due);
    await iphone.refresh();

    expect(iphone.memos.single.title, '交作业');
    expect(iphone.memos.single.id, windows.memos.single.id);

    await iphone.setMemoCompleted(iphone.memos.single, true);
    await windows.refresh();
    final completed = windows.memos.single;
    expect(completed.isCompleted, isTrue);
    expect(completed.dueAt, due);
    expect(completed.timeZone, 'Europe/Paris');

    await windows.setMemoCompleted(completed, false);
    await iphone.refresh();
    expect(iphone.memos.single.isCompleted, isFalse);
    expect(iphone.memos.single.id, completed.id);
  });
}
