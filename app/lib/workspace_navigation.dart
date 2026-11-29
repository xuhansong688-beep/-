import 'package:material_ui/material_ui.dart';

enum WorkspaceTab { journal, reminders }

class WorkspaceNavigation extends StatelessWidget {
  const WorkspaceNavigation({
    required this.selected,
    required this.onSelected,
    required this.bottomNavigation,
    required this.journal,
    required this.reminders,
    super.key,
  });

  final WorkspaceTab selected;
  final ValueChanged<WorkspaceTab> onSelected;
  final bool bottomNavigation;
  final Widget journal;
  final Widget reminders;

  @override
  Widget build(BuildContext context) {
    final body = IndexedStack(
      index: selected.index,
      sizing: StackFit.expand,
      children: [journal, reminders],
    );
    if (bottomNavigation) {
      return Column(
        children: [
          Expanded(child: body),
          NavigationBar(
            selectedIndex: selected.index,
            onDestinationSelected: (index) =>
                onSelected(WorkspaceTab.values[index]),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.book_outlined),
                selectedIcon: Icon(Icons.book),
                label: '日记',
              ),
              NavigationDestination(
                icon: Icon(Icons.notifications_outlined),
                selectedIcon: Icon(Icons.notifications),
                label: '提醒',
              ),
            ],
          ),
        ],
      );
    }
    return Row(
      children: [
        NavigationRail(
          selectedIndex: selected.index,
          labelType: NavigationRailLabelType.all,
          onDestinationSelected: (index) =>
              onSelected(WorkspaceTab.values[index]),
          destinations: const [
            NavigationRailDestination(
              icon: Icon(Icons.book_outlined),
              selectedIcon: Icon(Icons.book),
              label: Text('日记'),
            ),
            NavigationRailDestination(
              icon: Icon(Icons.notifications_outlined),
              selectedIcon: Icon(Icons.notifications),
              label: Text('提醒'),
            ),
          ],
        ),
        const VerticalDivider(width: 1),
        Expanded(child: body),
      ],
    );
  }
}
