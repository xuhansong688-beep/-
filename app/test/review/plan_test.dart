import 'dart:convert';

import 'package:daynote/review/plan_page.dart';
import 'package:daynote/sync/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'review_test.dart' show response;

void main() {
  testWidgets('keeps unselected items and adds the edited selection to memos', (
    tester,
  ) async {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final items = [
      <String, Object?>{'item_id': 'report', 'title': '交报告', 'time': '10:30'},
      <String, Object?>{'item_id': 'reading', 'title': '读书', 'time': null},
    ];
    var generated = false;
    var revision = 1;
    final plan = {'plan_id': 'plan', 'items': items};
    final client = DaynoteClient(
      Uri.parse('https://example.test'),
      transport: MockClient((request) async {
        final body = request.body.isEmpty
            ? null
            : jsonDecode(request.body) as Map<String, dynamic>;
        switch ((request.method, request.url.path)) {
          case ('GET', '/v1/reviews/review/plan'):
            return response({'plan': null});
          case ('POST', '/v1/reviews/review/plan'):
            generated = true;
            return response({...plan, 'revision': revision});
          case ('PUT', '/v1/plans/plan/items/reading'):
            expect(body, {'revision': 1, 'title': '读半小时书', 'time': '09:00'});
            items.last.addAll({'title': body!['title'], 'time': body['time']});
            return response({...plan, 'revision': ++revision});
          case ('POST', '/v1/plans/plan/memos'):
            final selected = body!['items'] as Map<String, dynamic>;
            expect(selected.keys, ['reading']);
            expect(body['revision'], 2);
            expect(
              DateTime.parse(selected['reading'] as String).toLocal().hour,
              9,
            );
            items.last['memo_id'] = 'memo';
            return response({
              'plan': {...plan, 'revision': ++revision},
              'memos': [
                {
                  'record_id': 'memo',
                  'kind': 'memo',
                  'version': 1,
                  'deleted': false,
                  'payload': {
                    'title': items.last['title'],
                    'due_at': selected['reading'],
                    'time_zone': 'UTC',
                  },
                },
              ],
            });
          default:
            throw StateError('Unexpected request ${request.url}');
        }
      }),
    );
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: PlanPage(
          client: client,
          reviewId: 'review',
          provider: 'example.test',
          targetDate: tomorrow,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(generated, isFalse);
    await tester.tap(find.text('生成明日计划'));
    await tester.pumpAndSettle();
    expect(client.memos, isEmpty);
    expect(
      tester
          .widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, '读书'))
          .onChanged,
      isNull,
    );
    await tester.tap(find.byTooltip('编辑 读书'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '读半小时书');
    await tester.tap(find.text('设定时间'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plan-hour')), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('读半小时书'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入备忘（1）'));
    await tester.pumpAndSettle();
    expect(client.memos.single.title, '读半小时书');
    expect(find.text('交报告'), findsOneWidget);
    expect(find.text('已加入备忘 · 09:00'), findsOneWidget);
  });
}
