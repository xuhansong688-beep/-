import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../reminders/time_wheel.dart';
import '../sync/api.dart';

class PlanPage extends StatefulWidget {
  const PlanPage({
    required this.client,
    required this.reviewId,
    required this.provider,
    required this.targetDate,
    super.key,
  });

  final DaynoteClient client;
  final String reviewId;
  final String provider;
  final DateTime targetDate;

  @override
  State<PlanPage> createState() => _PlanPageState();
}

class _PlanPageState extends State<PlanPage> {
  final _selected = <String>{};
  Map<String, dynamic>? _plan;
  String? _error;
  bool _busy = false;
  bool _loaded = false;
  bool _needsReload = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run(_load));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on DaynoteException catch (error) {
      _needsReload = _needsReload || error.status == 409;
      _error = switch (error.status) {
        403 => '请返回复盘页，重新确认 AI 授权。',
        409 => '明日计划已在另一台设备更新，请重新加载后再操作。',
        422 => '请确认所选事项在计划当天，并且提醒时间还没到。',
        502 || 503 => 'AI 暂时无法生成计划，请稍后重试。',
        _ => error.message,
      };
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    final response = await widget.client.getPlan(widget.reviewId);
    _plan = response['plan'] as Map<String, dynamic>?;
    _selected.clear();
    _loaded = true;
    _needsReload = false;
  }

  Future<void> _generate() async {
    _plan = await widget.client.generatePlan(
      widget.reviewId,
      widget.targetDate,
    );
  }

  Future<void> _edit(_PlanItem item) async {
    final draft = await showDialog<_PlanDraft>(
      context: context,
      builder: (_) => _EditPlanItem(item),
    );
    if (draft == null || !mounted) return;
    await _run(() async {
      _plan = await widget.client.editPlanItem(
        _plan!['plan_id'] as String,
        item.id,
        revision: _plan!['revision'] as int,
        title: draft.title,
        time: _clock(draft.time),
      );
      if (!_canSchedule(draft.time)) _selected.remove(item.id);
    });
  }

  DateTime? _localDue(TimeOfDay? time) {
    if (time == null) return null;
    final date = widget.targetDate;
    final due = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    return due.hour == time.hour && due.minute == time.minute ? due : null;
  }

  bool _canSchedule(TimeOfDay? time) =>
      _localDue(time)?.isAfter(DateTime.now()) ?? false;

  Future<void> _addMemos(List<_PlanItem> items) async {
    final chosen = {
      for (final item in items)
        if (_selected.contains(item.id) && _canSchedule(item.time))
          item.id: _localDue(item.time)!,
    };
    if (chosen.isEmpty) {
      setState(() => _error = '所选时间已经过去，请重新选择。');
      return;
    }
    await _run(() async {
      _plan = await widget.client.addPlanMemos(
        _plan!['plan_id'] as String,
        _plan!['revision'] as int,
        chosen,
      );
      _selected.clear();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('已将 ${chosen.length} 项加入备忘')));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final date = MaterialLocalizations.of(context)
        .formatFullDate(widget.targetDate);
    final plan = _plan;
    final items = [
      for (final row in (plan?['items'] as List? ?? const []))
        _PlanItem(row as Map<String, dynamic>),
    ];
    final canEdit = !_busy && !_needsReload;
    final count = items
        .where((item) => _selected.contains(item.id) && _canSchedule(item.time))
        .length;
    return Scaffold(
      appBar: AppBar(title: const Text('明日计划')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(date, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                if (_busy) const LinearProgressIndicator(),
                if (_error case final error?) ...[
                  const SizedBox(height: 8),
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  if (!_loaded || _needsReload)
                    TextButton(
                      onPressed: _busy ? null : () => _run(_load),
                      child: const Text('重新加载'),
                    ),
                ],
                if (_loaded && plan == null) ...[
                  Text('生成时会把日记、复盘对话，以及日记当天和计划当天的备忘发送给 ${widget.provider}。'),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: canEdit ? () => _run(_generate) : null,
                    icon: const Icon(Icons.auto_awesome),
                    label: Text(_busy ? '正在生成…' : '生成明日计划'),
                  ),
                ],
                if (plan != null && items.isEmpty)
                  const Text('这次复盘没有提炼出新的计划事项。'),
                if (items.isNotEmpty) ...[
                  const Text('勾选要加入备忘的事项。时间待定的项目会留在计划里。'),
                  const SizedBox(height: 12),
                  for (final item in items)
                    Card(
                      child: Row(
                        children: [
                          Expanded(
                            child: CheckboxListTile(
                              controlAffinity: ListTileControlAffinity.leading,
                              title: Text(item.title),
                              subtitle: Text(
                                item.added
                                    ? '已加入备忘 · ${_clock(item.time)}'
                                    : switch (item.time) {
                                        null => '待定时间',
                                        _ when !_canSchedule(item.time) =>
                                          '${_clock(item.time)} · 无法安排提醒',
                                        _ => _clock(item.time)!,
                                      },
                              ),
                              value:
                                  item.added ||
                                  (_selected.contains(item.id) &&
                                      _canSchedule(item.time)),
                              onChanged:
                                  canEdit &&
                                      !item.added &&
                                      _canSchedule(item.time)
                                  ? (checked) => setState(() {
                                      if (checked == true) {
                                        _selected.add(item.id);
                                      } else {
                                        _selected.remove(item.id);
                                      }
                                    })
                                  : null,
                            ),
                          ),
                          if (!item.added)
                            IconButton(
                              tooltip: '编辑 ${item.title}',
                              onPressed: canEdit ? () => _edit(item) : null,
                              icon: const Icon(Icons.edit_outlined),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: canEdit && count > 0
                        ? () => _addMemos(items)
                        : null,
                    child: Text(count == 0 ? '加入备忘' : '加入备忘（$count）'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlanItem {
  _PlanItem(Map<String, dynamic> data)
    : id = data['item_id'] as String,
      title = data['title'] as String,
      added = data['memo_id'] != null,
      time = _parseTime(data['time'] as String?);

  final String id;
  final String title;
  final bool added;
  final TimeOfDay? time;
}

class _PlanDraft {
  const _PlanDraft(this.title, this.time);

  final String title;
  final TimeOfDay? time;
}

class _EditPlanItem extends StatefulWidget {
  const _EditPlanItem(this.item);

  final _PlanItem item;

  @override
  State<_EditPlanItem> createState() => _EditPlanItemState();
}

class _EditPlanItemState extends State<_EditPlanItem> {
  late final _title = TextEditingController(text: widget.item.title);
  late TimeOfDay? _time = widget.item.time;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final time = _time;
    return AlertDialog(
      title: const Text('编辑计划事项'),
      scrollable: true,
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: '事项'),
              maxLength: 1000,
              onChanged: (_) => setState(() {}),
            ),
            if (time == null)
              OutlinedButton.icon(
                onPressed: () =>
                    setState(() => _time = const TimeOfDay(hour: 9, minute: 0)),
                icon: const Icon(Icons.schedule),
                label: const Text('设定时间'),
              )
            else ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TimeWheel(
                      label: '小时',
                      wheelKey: const Key('plan-hour'),
                      count: 24,
                      value: time.hour,
                      onChanged: (hour) =>
                          _time = TimeOfDay(hour: hour, minute: _time!.minute),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TimeWheel(
                      label: '分钟',
                      wheelKey: const Key('plan-minute'),
                      count: 60,
                      value: time.minute,
                      onChanged: (minute) =>
                          _time = TimeOfDay(hour: _time!.hour, minute: minute),
                    ),
                  ),
                ],
              ),
              TextButton(
                onPressed: () => setState(() => _time = null),
                child: const Text('时间待定'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _title.text.trim().isEmpty
              ? null
              : () => Navigator.pop(
                  context,
                  _PlanDraft(_title.text.trim(), _time),
                ),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

TimeOfDay? _parseTime(String? value) => value == null
    ? null
    : TimeOfDay(
        hour: int.parse(value.substring(0, 2)),
        minute: int.parse(value.substring(3)),
      );

String? _clock(TimeOfDay? time) => time == null
    ? null
    : '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
