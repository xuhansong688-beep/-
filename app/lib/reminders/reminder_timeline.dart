import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../sync/api.dart';

class ReminderTimeline extends StatefulWidget {
  const ReminderTimeline({
    required this.memos,
    this.initialDay,
    this.onCreate,
    this.onEdit,
    this.onDelete,
    this.onToggle,
    this.controls = const [],
    this.canEdit = true,
    super.key,
  });

  final List<Memo> memos;
  final DateTime? initialDay;
  final ValueChanged<DateTime>? onCreate;
  final ValueChanged<Memo>? onEdit;
  final ValueChanged<Memo>? onDelete;
  final void Function(Memo, bool)? onToggle;
  final List<Widget> controls;
  final bool canEdit;

  @override
  State<ReminderTimeline> createState() => _ReminderTimelineState();
}

class _ReminderTimelineState extends State<ReminderTimeline> {
  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];
  late DateTime _day = DateUtils.dateOnly(widget.initialDay ?? DateTime.now());
  bool _week = false;
  double _drag = 0;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  DateTime _offset(DateTime day, int days) =>
      DateTime(day.year, day.month, day.day + days);
  String _date(DateTime day) => '${day.month}月${day.day}日';
  String _time(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  String _dayKey(DateTime day) => day.toIso8601String().split('T').first;

  void _move(int direction) {
    setState(() => _day = _offset(_day, direction * (_week ? 7 : 1)));
    _resetScroll();
  }

  void _openDay(DateTime date) {
    setState(() {
      _day = DateUtils.dateOnly(date);
      _week = false;
    });
    _resetScroll();
  }

  void _toggleWeek() {
    setState(() => _week = !_week);
    _resetScroll();
  }

  void _resetScroll() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  List<_TimelineEntry> _entries(DateTime day) {
    final entries = <_TimelineEntry>[];
    for (final memo in widget.memos) {
      final plan = memo.dueAt?.toLocal();
      final completed = memo.isCompleted ? memo.completedAt?.toLocal() : null;
      if (completed != null && DateUtils.isSameDay(day, completed)) {
        entries.add(_TimelineEntry(memo, completed, true));
      } else if (plan != null && DateUtils.isSameDay(day, plan)) {
        entries.add(_TimelineEntry(memo, plan, false));
      }
    }
    entries.sort((left, right) {
      final timeOrder = left.at.compareTo(right.at);
      return timeOrder == 0
          ? left.memo.title.compareTo(right.memo.title)
          : timeOrder;
    });
    return entries;
  }

  String _description(_TimelineEntry entry) {
    final planned = entry.memo.dueAt?.toLocal();
    final completed = entry.memo.completedAt?.toLocal();
    String stamp(DateTime time) => DateUtils.isSameDay(entry.at, time)
        ? _time(time)
        : '${_date(time)} ${_time(time)}';
    return [
      if (planned != null) '计划 ${stamp(planned)}',
      if (entry.memo.isCompleted && completed != null) '完成 ${stamp(completed)}',
      if (entry.memo.isCompleted && completed == null) '完成时间未记录',
      if (entry.memo.status == 'cancelled') '已取消',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final start = _offset(_day, 1 - _day.weekday);
    final days = List.generate(7, (index) => _offset(start, index));
    final today = DateUtils.isSameDay(_day, DateTime.now());
    final entries = _entries(_day);
    final unscheduled = widget.memos
        .where((memo) => memo.dueAt == null && memo.completedAt == null)
        .toList();
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: GestureDetector(
          key: const Key('timeline-swipe'),
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => _drag = 0,
          onHorizontalDragUpdate: (details) => _drag += details.delta.dx,
          onHorizontalDragEnd: (_) {
            if (_drag.abs() > 40) _move(_drag < 0 ? 1 : -1);
          },
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Column(
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('提醒', style: theme.textTheme.headlineMedium),
                          ...widget.controls,
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          tooltip: _week ? '上一周' : '前一天',
                          icon: const Icon(Icons.chevron_left),
                          onPressed: () => _move(-1),
                        ),
                        Expanded(
                          child: Text(
                            _week
                                ? '${_date(start)} — ${_date(days.last)}'
                                : '${_date(_day)} · 周${_weekdays[_day.weekday - 1]}',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          tooltip: _week ? '下一周' : '后一天',
                          icon: const Icon(Icons.chevron_right),
                          onPressed: () => _move(1),
                        ),
                        IconButton(
                          tooltip: _week ? '查看当天' : '查看一周',
                          icon: Icon(_week ? Icons.zoom_in : Icons.zoom_out),
                          onPressed: _toggleWeek,
                        ),
                      ],
                    ),
                    if (!today)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => _openDay(DateTime.now()),
                          child: const Text('回到今天'),
                        ),
                      ),
                    if (!_week)
                      Row(
                        children: [
                          for (final day in days)
                            Expanded(child: _dayButton(day)),
                        ],
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
                  children: [
                    if (_week)
                      _weekOverview(days)
                    else ...[
                      _TimeGrid(
                        entries: entries,
                        itemBuilder: (entry) => _memoCard(
                          entry.memo,
                          _description(entry),
                          inGrid: true,
                        ),
                      ),
                      if (widget.onCreate != null)
                        Align(
                          alignment: Alignment.center,
                          child: FilledButton.icon(
                            onPressed: widget.canEdit
                                ? () => widget.onCreate!(_day)
                                : null,
                            icon: const Icon(Icons.add),
                            label: const Text('新建备忘'),
                          ),
                        ),
                      if (today && unscheduled.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        Text('待安排', style: theme.textTheme.titleMedium),
                        for (final memo in unscheduled)
                          _memoCard(
                            memo,
                            memo.isCompleted ? '已完成 · 未设置时间' : '未设置时间',
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dayButton(DateTime day) {
    final selected = DateUtils.isSameDay(_day, day);
    final style = ButtonStyle(
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
      minimumSize: const WidgetStatePropertyAll(Size.zero),
      backgroundColor: selected
          ? WidgetStatePropertyAll(
              Theme.of(context).colorScheme.secondaryContainer,
            )
          : null,
    );
    return TextButton(
      style: style,
      onPressed: () => _openDay(day),
      child: Column(
        children: [Text('周${_weekdays[day.weekday - 1]}'), Text('${day.day}')],
      ),
    );
  }

  Widget _weekOverview(List<DateTime> days) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 8.0;
      final columns = (constraints.maxWidth / 112).floor().clamp(2, 7);
      final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final day in days)
            SizedBox(
              width: width,
              child: OutlinedButton(
                key: Key('week-day-${_dayKey(day)}'),
                onPressed: () => _openDay(day),
                style: OutlinedButton.styleFrom(
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(10)),
                  ),
                  padding: const EdgeInsets.symmetric(
                    vertical: 11,
                    horizontal: 5,
                  ),
                ),
                child: Column(
                  children: [
                    Text('周${_weekdays[day.weekday - 1]} · ${day.day}日'),
                    const SizedBox(height: 8),
                    _TimeGrid(
                      entries: _entries(day),
                      compact: true,
                      itemBuilder: _previewItem,
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _previewItem(_TimelineEntry entry) => Row(
    children: [
      Icon(
        entry.memo.isCompleted ? Icons.check_circle : Icons.circle_outlined,
        size: 12,
      ),
      const SizedBox(width: 3),
      Expanded(
        child: Text(
          entry.memo.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ),
    ],
  );

  Widget _memoCard(Memo memo, String description, {bool inGrid = false}) =>
      Card(
        margin: inGrid ? EdgeInsets.zero : null,
        child: ListTile(
          dense: inGrid,
          isThreeLine: inGrid,
          leading: Semantics(
            label: '${memo.title}的完成状态',
            child: Checkbox(
              value: memo.isCompleted,
              onChanged: widget.onToggle == null || !widget.canEdit
                  ? null
                  : (selected) => widget.onToggle!(memo, selected == true),
            ),
          ),
          title: Text(
            memo.title,
            maxLines: inGrid ? 1 : null,
            overflow: inGrid ? TextOverflow.ellipsis : null,
            style: memo.isCompleted
                ? const TextStyle(decoration: TextDecoration.lineThrough)
                : null,
          ),
          subtitle: Text(description, maxLines: inGrid ? 2 : null),
          onTap: widget.onEdit == null || !widget.canEdit
              ? null
              : () => widget.onEdit!(memo),
          trailing: widget.onDelete == null
              ? null
              : IconButton(
                  tooltip: '删除备忘',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: widget.canEdit
                      ? () => widget.onDelete!(memo)
                      : null,
                ),
        ),
      );
}

class _TimelineEntry {
  const _TimelineEntry(this.memo, this.at, this.actual);

  final Memo memo;
  final DateTime at;
  final bool actual;

  String get identity => 'timeline-${actual ? 'done' : 'plan'}-${memo.id}';
}

class _TimePlacement {
  const _TimePlacement({
    required this.entry,
    required this.anchor,
    required this.top,
  });

  final _TimelineEntry entry;
  final double anchor;
  final double top;
}

class _TimeGrid extends StatelessWidget {
  const _TimeGrid({
    required this.entries,
    required this.itemBuilder,
    this.compact = false,
  });

  final List<_TimelineEntry> entries;
  final Widget Function(_TimelineEntry) itemBuilder;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hourExtent = compact ? 11.0 : 56.0;
    final rail = compact ? 22.0 : 50.0;
    final inset = compact ? 9.0 : 14.0;
    final cardHeight = compact ? 17.0 : 76.0;
    final labelAnchor = compact ? 8.0 : 23.0;
    final connectorWidth = compact ? 8.0 : 16.0;
    final lastTick = inset + 24 * hourExtent;
    final markerSize = compact ? 5.0 : 8.0;
    final step = compact ? 6 : 1;
    final placements = <_TimePlacement>[];
    var nextTop = 0.0;
    for (final entry in entries) {
      final time = entry.at;
      final anchor =
          inset +
          (time.hour + time.minute / 60 + time.second / 3600) * hourExtent;
      final top = math.max(anchor - labelAnchor, nextTop);
      placements.add(_TimePlacement(entry: entry, anchor: anchor, top: top));
      nextTop = top + cardHeight + (compact ? 2 : 7);
    }

    return SizedBox(
      height: math.max(lastTick + 17, nextTop),
      width: double.infinity,
      child: Stack(
        children: [
          Positioned(
            left: rail,
            top: inset,
            height: 24 * hourExtent,
            width: 1,
            child: ColoredBox(color: colors.outlineVariant),
          ),
          for (var hour = 0; hour <= 24; hour += step) ...[
            Positioned(
              left: rail,
              right: 0,
              top: inset + hour * hourExtent,
              height: 1,
              child: ColoredBox(color: colors.outlineVariant),
            ),
            Positioned(
              left: 0,
              top: inset + hour * hourExtent - 8,
              width: rail - 4,
              height: 16,
              child: Align(
                key: compact
                    ? null
                    : Key('timeline-hour-${hour.toString().padLeft(2, '0')}'),
                alignment: Alignment.centerLeft,
                child: Text(
                  compact
                      ? hour.toString().padLeft(2, '0')
                      : '${hour.toString().padLeft(2, '0')}:00',
                  style: TextStyle(
                    fontSize: compact ? 9 : 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
          for (final item in placements) ...[
            if ((item.anchor - item.top - labelAnchor).abs() > 1)
              Positioned(
                left: rail,
                top: math.min(item.anchor, item.top + labelAnchor),
                width: 1,
                height: (item.anchor - item.top - labelAnchor).abs(),
                child: ColoredBox(color: colors.primary),
              ),
            Positioned(
              left: rail,
              top: item.top + labelAnchor,
              height: 1,
              width: connectorWidth - 2,
              child: ColoredBox(color: colors.primary),
            ),
            Positioned(
              left: rail - markerSize / 2,
              top: item.anchor - markerSize / 2,
              height: markerSize,
              width: markerSize,
              child: DecoratedBox(
                key: compact ? null : Key('${item.entry.identity}-anchor'),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: item.entry.memo.isCompleted
                      ? colors.tertiary
                      : colors.primary,
                ),
              ),
            ),
            Positioned(
              left: rail + connectorWidth,
              right: 0,
              top: item.top,
              height: cardHeight,
              child: KeyedSubtree(
                key: compact ? null : Key(item.entry.identity),
                child: itemBuilder(item.entry),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
