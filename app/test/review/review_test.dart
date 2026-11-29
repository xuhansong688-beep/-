import 'dart:convert';

import 'package:daynote/journal/journal_page.dart';
import 'package:daynote/sync/api.dart';
import 'package:daynote/sync/offline_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('typing only saves a draft and finishing asks before sending', (
    tester,
  ) async {
    final store = JournalStore.memory();
    var consent = false;
    var reviews = 0;
    final transport = MockClient((request) async {
      switch (request.url.path) {
        case '/v1/sync':
          final input = jsonDecode(request.body) as Map<String, dynamic>;
          final mutations = (input['mutations'] as List)
              .cast<Map<String, dynamic>>();
          final results = [
            for (final entry in mutations)
              {
                'operation_id': entry['operation_id'],
                'status': 'applied',
                'record': {
                  'record_id': entry['record_id'],
                  'kind': 'journal',
                  'version': 1,
                  'deleted': false,
                  'payload': entry['payload'],
                },
              },
          ];
          return response({
            'cursor': 1,
            'has_more': false,
            'changes': [],
            'results': results,
          });
        case '/v1/review-settings':
          if (request.method == 'PUT') consent = true;
          return response({
            'configured': true,
            'provider': 'model.example.test',
            'consent': consent,
            'tone': 'brother',
          });
        case '/v1/reviews':
          expect(consent, isTrue);
          reviews++;
          return response({
            'review_id': 'review',
            'tone': 'brother',
            'messages': [
              {'role': 'assistant', 'text': '今天完成了报告。'},
            ],
          });
        case '/v1/reviews/review/plan':
          expect(request.method, 'GET');
          return response({'plan': null});
      }
      return http.Response('', 404);
    });
    final client = DaynoteClient(
      Uri.parse('https://example.test'),
      transport: transport,
    );
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: JournalPage(store: store, client: client),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '日记正文'), '我完成了报告。');
    await tester.pump();
    expect(reviews, 0);
    expect(find.text('已自动保存到本机'), findsOneWidget);

    final finish = find.text('写完了');
    await tester.ensureVisible(finish);
    await tester.tap(finish);
    await tester.pumpAndSettle();
    expect(reviews, 0);
    await tester.tap(find.text('允许并开始'));
    await tester.pumpAndSettle();
    expect(reviews, 1);
    expect(find.text('今天完成了报告。'), findsOneWidget);
    await tester.tap(find.text('明日计划'));
    await tester.pumpAndSettle();
    expect(find.text('生成明日计划'), findsOneWidget);
  });
}

http.Response response(Map<String, Object?> contents) =>
    http.Response.bytes(utf8.encode(jsonEncode(contents)), 200);
