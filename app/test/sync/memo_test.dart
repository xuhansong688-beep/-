import 'dart:convert';

import 'package:daynote/sync/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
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
          'version': 1,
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

    await windows.saveMemo(title: '交作业', timeZone: 'Europe/Paris');
    await iphone.refresh();

    expect(iphone.memos.single.title, '交作业');
    expect(iphone.memos.single.id, windows.memos.single.id);
  });
}
