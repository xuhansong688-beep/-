import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

class TimeWheel extends StatefulWidget {
  const TimeWheel({
    required this.label,
    required this.wheelKey,
    required this.count,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String label;
  final Key wheelKey;
  final int count;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<TimeWheel> createState() => _TimeWheelState();
}

class _TimeWheelState extends State<TimeWheel> {
  static const double _itemExtent = 34;
  late final _controller = FixedExtentScrollController(
    initialItem: widget.value,
    keepScrollOffset: false,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final behavior = ScrollConfiguration.of(context);
    return Column(
      children: [
        Text(widget.label, style: theme.textTheme.labelLarge),
        SizedBox(
          height: _itemExtent * 3,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                height: _itemExtent,
                decoration: BoxDecoration(
                  color: theme.colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              Semantics(
                label: widget.label,
                child: ListWheelScrollView.useDelegate(
                  key: widget.wheelKey,
                  controller: _controller,
                  itemExtent: _itemExtent,
                  overAndUnderCenterOpacity: 0.5,
                  scrollBehavior: behavior.copyWith(
                    dragDevices: {
                      ...behavior.dragDevices,
                      PointerDeviceKind.mouse,
                    },
                    physics: const FixedExtentScrollPhysics(),
                  ),
                  onSelectedItemChanged: widget.onChanged,
                  childDelegate: ListWheelChildBuilderDelegate(
                    childCount: widget.count,
                    builder: (context, index) => Center(
                      child: Text(
                        index.toString().padLeft(2, '0'),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
