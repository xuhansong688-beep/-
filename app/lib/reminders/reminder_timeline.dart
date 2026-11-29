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

  DateTime _offset(DateTime day, int days) =>
      DateTime(day.year, day.month, day.day + days);
  String _date(DateTime day) => '${day.month}月${day.day}日';
  String _time(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  String _dayKey(DateTime day) => day.toIso8601String().split('T').first;

  void _move(int direction) =>
      setState(() => _day = _offset(_day, direction * (_week ? 7 : 1)));

  void _openDay(DateTime date) => setState(() {
    _day = DateUtils.dateOnly(date);
    _week = false;
  });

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
    if (entry.actual) {
      if (planned == null) return '实际完成';
      final day = DateUtils.isSameDay(entry.at, planned)
          ? ''
          : '${_date(planned)} ';
      return '已完成 · 原定 $day${_time(planned)}';
    }
    if (entry.memo.isCompleted) {
      if (completed == null) return '已完成';
      return '${_date(completed)} ${_time(completed)} 完成';
    }
    return entry.memo.status == 'cancelled' ? '已取消' : '计划时间';
  }

  Future<void> _reviewDay(List<_TimelineEntry> entries) async {
    final completed = entries.where((item) => item.actual).toList();
    final pending = entries
        .where((item) => item.memo.status == 'active')
        .toList();
    final other = entries
        .where((item) => item.memo.isCompleted && !item.actual)
        .toList();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${_date(_day)}回顾'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '已完成 ${completed.length} 项',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final item in completed)
                Text('${_time(item.at)}  ${item.memo.title}'),
              const SizedBox(height: 12),
              Text(
                '未完成 ${pending.length} 项',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final item in pending)
                Text('${_time(item.at)}  ${item.memo.title}'),
              if (other.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('其他已完成安排', style: Theme.of(context).textTheme.titleMedium),
                for (final item in other)
                  Text('${item.memo.title} · ${_description(item)}'),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('返回时间轴'),
          ),
        ],
      ),
    );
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
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 48),
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('提醒', style: theme.textTheme.headlineMedium),
                  if (widget.onCreate != null)
                    FilledButton.icon(
                      onPressed: widget.canEdit
                          ? () => widget.onCreate!(_day)
                          : null,
                      icon: const Icon(Icons.add),
                      label: const Text('新建备忘'),
                    ),
                  ...widget.controls,
                ],
              ),
              const SizedBox(height: 12),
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
                    onPressed: () => setState(() => _week = !_week),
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
              if (_week)
                _weekOverview(days)
              else ...[
                Row(
                  children: [
                    for (final day in days) Expanded(child: _dayButton(day)),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => _reviewDay(entries),
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('回顾这一天'),
                  ),
                ),
                if (entries.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Text('这天没有安排或完成记录。'),
                  ),
                for (final entry in entries) _timelineRow(entry),
                if (today && unscheduled.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text('待安排', style: theme.textTheme.titleMedium),
                  for (final memo in unscheduled)
                    _memoCard(memo, memo.isCompleted ? '已完成 · 未设置时间' : '未设置时间'),
                ],
              ],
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
                  padding: const EdgeInsets.symmetric(
                    vertical: 11,
                    horizontal: 5,
                  ),
                ),
                child: Column(
                  children: [
                    Text('周${_weekdays[day.weekday - 1]} · ${day.day}日'),
                    Text(
                      '计划 ${widget.memos.where((memo) => DateUtils.isSameDay(memo.dueAt?.toLocal(), day)).length}',
                    ),
                    Text(
                      '完成 ${_entries(day).where((item) => item.actual).length}',
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _timelineRow(_TimelineEntry entry) => IntrinsicHeight(
    key: Key('timeline-${entry.actual ? 'done' : 'plan'}-${entry.memo.id}'),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 22, right: 8),
          child: SizedBox(width: 42, child: Text(_time(entry.at))),
        ),
        VerticalDivider(
          width: 8,
          thickness: 1,
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        Expanded(child: _memoCard(entry.memo, _description(entry))),
      ],
    ),
  );

  Widget _memoCard(Memo memo, String description) => Card(
    child: ListTile(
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
        style: memo.isCompleted
            ? const TextStyle(decoration: TextDecoration.lineThrough)
            : null,
      ),
      subtitle: Text(description),
      onTap: widget.onEdit == null || !widget.canEdit
          ? null
          : () => widget.onEdit!(memo),
      trailing: widget.onDelete == null
          ? null
          : IconButton(
              tooltip: '删除备忘',
              icon: const Icon(Icons.delete_outline),
              onPressed: widget.canEdit ? () => widget.onDelete!(memo) : null,
            ),
    ),
  );
}

class _TimelineEntry {
  const _TimelineEntry(this.memo, this.at, this.actual);

  final Memo memo;
  final DateTime at;
  final bool actual;
}
