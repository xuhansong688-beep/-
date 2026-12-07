import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../review/review_page.dart';
import '../sync/api.dart';
import '../sync/offline_queue.dart';

class JournalPage extends StatefulWidget {
  const JournalPage({
    required this.store,
    this.client,
    this.reminders = const [],
    this.onToggleReminder,
    this.showReminders = false,
    this.embedded = false,
    this.openTodayRequest = 0,
    this.onFinished,
    super.key,
  });

  final JournalStore store;
  final DaynoteClient? client;
  final List<Memo> reminders;
  final void Function(Memo, bool)? onToggleReminder;
  final bool showReminders;
  final bool embedded;
  final int openTodayRequest;
  final ValueChanged<String>? onFinished;

  @override
  State<JournalPage> createState() => _JournalPageState();
}

class _JournalPageState extends State<JournalPage> {
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  late final TextEditingController _editor;
  bool _syncing = false;
  String? _error;

  String get _day =>
      DateUtils.dateOnly(_date).toIso8601String().split('T').first;

  @override
  void initState() {
    super.initState();
    _editor = TextEditingController(text: widget.store.entry(_day)?.text);
    if (widget.client != null) unawaited(_sync());
  }

  @override
  void didUpdateWidget(covariant JournalPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.openTodayRequest != oldWidget.openTodayRequest) {
      _showDate(DateTime.now());
    }
  }

  @override
  void dispose() {
    _editor.dispose();
    widget.store.close();
    super.dispose();
  }

  Future<void> _sync() async {
    final client = widget.client;
    if (client == null || _syncing) return;
    setState(() {
      _syncing = true;
      _error = null;
    });
    try {
      var more = true;
      while (more) {
        final pending = widget.store.pending;
        final result = await client.syncRecords(widget.store.cursor, pending);
        if (!mounted) return;
        widget.store.applyPage(
          cursor: result['cursor'] as int,
          changes: (result['changes'] as List).cast<Map<String, Object?>>(),
          results: (result['results'] as List).cast<Map<String, Object?>>(),
        );
        more = result['has_more'] == true || pending.length == 100;
      }
      final updated = widget.store.entry(_day)?.text ?? '';
      if (_editor.text != updated) _editor.text = updated;
    } on DaynoteException catch (error) {
      if (mounted) _error = '日记保存在本机。同步失败：${error.message}';
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _chooseDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1970),
      lastDate: DateUtils.dateOnly(DateTime.now()),
      cancelText: '取消',
      confirmText: '确定',
    );
    if (!mounted || date == null) return;
    setState(() => _showDate(date));
  }

  void _showDate(DateTime date) {
    _date = DateUtils.dateOnly(date);
    _editor.text = widget.store.entry(_day)?.text ?? '';
  }

  Future<void> _finish() async {
    final day = _day;
    final client = widget.client;
    setState(() {
      widget.store.save(day, _editor.text, finished: true);
      if (client == null) _error = '日记已保存到本机，联网登录后可以打开复盘。';
    });
    widget.onFinished?.call(day);
    if (client == null) return;
    await _sync();
    if (!mounted) return;
    final entry = widget.store.entry(day);
    if (entry == null ||
        entry.operationId != null ||
        entry.other != null ||
        !entry.finished ||
        _error != null) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReviewPage(
          client: client,
          journalId: JournalStore.recordId(day),
          journalDate: DateTime.parse(day),
        ),
      ),
    );
  }

  void _resolve({required bool keepLocal}) {
    setState(() {
      widget.store.resolve(_day, keepLocal: keepLocal);
      _editor.text = widget.store.entry(_day)?.text ?? '';
    });
    unawaited(_sync());
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.store.entry(_day);
    final other = entry?.other;
    final theme = Theme.of(context);
    final date = MaterialLocalizations.of(context).formatFullDate(_date);
    final dayReminders = widget.reminders
        .where((memo) => DateUtils.isSameDay(memo.dueAt?.toLocal(), _date))
        .toList();
    final status = other != null
        ? '需要选择一个版本'
        : entry == null
        ? '尚无日记'
        : entry.finished
        ? (entry.operationId == null ? '已写完' : '已写完，等待同步')
        : (entry.operationId == null ? '草稿已同步' : '已自动保存到本机');

    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(
              title: const Text('日记'),
              actions: [
                if (widget.client != null)
                  IconButton(
                    icon: const Icon(Icons.sync),
                    tooltip: '同步日记',
                    onPressed: _syncing ? null : _sync,
                  ),
              ],
            ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
            children: [
              if (widget.embedded) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text('日记', style: theme.textTheme.headlineMedium),
                    ),
                    IconButton(
                      icon: const Icon(Icons.sync),
                      tooltip: '同步日记',
                      onPressed: _syncing ? null : _sync,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              OutlinedButton.icon(
                onPressed: _syncing ? null : _chooseDate,
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(date),
              ),
              const SizedBox(height: 12),
              Text(status, style: theme.textTheme.labelLarge),
              if (_syncing) const LinearProgressIndicator(),
              if (_error case final error?)
                Text(error, style: TextStyle(color: theme.colorScheme.error)),
              const SizedBox(height: 18),
              if (widget.showReminders || widget.reminders.isNotEmpty) ...[
                _reminderChecklist(dayReminders),
                const SizedBox(height: 18),
              ],
              if (other != null) ...[
                _version('本机的版本', entry!, () => _resolve(keepLocal: true)),
                const SizedBox(height: 12),
                _version('另一台设备的版本', other, () => _resolve(keepLocal: false)),
              ] else ...[
                TextField(
                  controller: _editor,
                  readOnly: _syncing,
                  minLines: 10,
                  maxLines: 18,
                  maxLength: 100000,
                  decoration: const InputDecoration(
                    labelText: '日记正文',
                    alignLabelWithHint: true,
                  ),
                  onChanged: (value) => setState(
                    () => widget.store.save(_day, value, finished: false),
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(
                    onPressed: _syncing || _editor.text.trim().isEmpty
                        ? null
                        : _finish,
                    child: Text(
                      entry?.finished == true && widget.client != null
                          ? '打开复盘'
                          : '写完了',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _reminderChecklist(List<Memo> reminders) {
    final finished = reminders.where((memo) => memo.isCompleted).length;
    final toggle = widget.onToggleReminder;
    return Card(
      child: ExpansionTile(
        initiallyExpanded: true,
        title: const Text('当天提醒'),
        subtitle: reminders.isEmpty
            ? const Text('这天没有安排提醒')
            : Text('$finished / ${reminders.length} 已完成'),
        children: [
          for (final memo in reminders)
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              value: memo.isCompleted,
              onChanged: toggle == null
                  ? null
                  : (value) => toggle(memo, value == true),
              title: Text(
                memo.title,
                style: memo.isCompleted
                    ? const TextStyle(decoration: TextDecoration.lineThrough)
                    : null,
              ),
              subtitle: Text(
                TimeOfDay.fromDateTime(memo.dueAt!.toLocal()).format(context),
              ),
            ),
        ],
      ),
    );
  }

  Widget _version(String label, JournalEntry entry, VoidCallback choose) =>
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              SelectableText(entry.text.isEmpty ? '空白草稿' : entry.text),
              TextButton(
                onPressed: _syncing ? null : choose,
                child: const Text('保留这一版'),
              ),
            ],
          ),
        ),
      );
}
