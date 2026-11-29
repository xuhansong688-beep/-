import 'package:daynote/workspace_navigation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final bottom in [false, true]) {
    testWidgets(
      'switches between peer destinations with bottom navigation $bottom',
      (tester) async {
        var selected = WorkspaceTab.journal;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => WorkspaceNavigation(
                  selected: selected,
                  onSelected: (value) => setState(() => selected = value),
                  bottomNavigation: bottom,
                  journal: const TextField(key: Key('test-journal-field')),
                  reminders: const Text('提醒内容'),
                ),
              ),
            ),
          ),
        );
        expect(
          find.byType(bottom ? NavigationBar : NavigationRail),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('test-journal-field')),
          '日记草稿',
        );
        await tester.tap(find.text('提醒'));
        await tester.pumpAndSettle();
        expect(find.text('提醒内容'), findsOneWidget);
        expect(
          find.byKey(const Key('test-journal-field')).hitTestable(),
          findsNothing,
        );
        await tester.tap(find.text('日记'));
        await tester.pumpAndSettle();
        expect(find.text('日记草稿').hitTestable(), findsOneWidget);
      },
    );
  }
}
