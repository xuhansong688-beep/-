import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../journal/journal_page.dart';
import '../sync/api.dart';
import '../sync/offline_queue.dart';
import '../workspace_navigation.dart';
import 'reminder_settings.dart';

class MemoPage extends StatefulWidget {
  const MemoPage({super.key});

  @override
  State<MemoPage> createState() => _MemoPageState();
}

class _MemoPageState extends State<MemoPage> {
  final _endpoint = TextEditingController(
    text: const String.fromEnvironment(
      'DAYNOTE_URL',
      defaultValue: 'http://127.0.0.1:8000',
    ),
  );
  final _username = TextEditingController(text: 'owner');
  final _password = TextEditingController();
  final _settings = ReminderSettings();
  final _isIphone = defaultTargetPlatform == TargetPlatform.iOS;
  DaynoteClient? _client;
  JournalStore? _journalStore;
  WorkspaceTab _selectedTab = WorkspaceTab.reminders;
  bool _busy = false;
  bool _pushReady = false;
  bool _pushEvent = false;
  bool _openMemoEvent = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_isIphone) _settings.listen(_onPushEvent);
  }

  @override
  void dispose() {
    if (_isIphone) _settings.listen(null);
    _endpoint.dispose();
    _username.dispose();
    _password.dispose();
    _client?.close();
    super.dispose();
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
      if (mounted) setState(() => _error = error.message);
    } on PlatformException {
      if (mounted) setState(() => _error = '无法获取通知状态，请稍后重试。');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _drainPushEvents();
      }
    }
  }

  Future<void> _signIn() async {
    final client = DaynoteClient(Uri.tryParse(_endpoint.text.trim()) ?? Uri());
    try {
      await client.signIn(_username.text.trim(), _password.text);
      await client.refresh();
    } catch (_) {
      client.close();
      rethrow;
    }
    if (!mounted) {
      client.close();
      return;
    }
    _password.clear();
    setState(() => _client = client);
    if (_isIphone) {
      await _enablePush(prompt: false);
      _openMemoEvent = true;
    }
  }

  Future<void> _signOut() async {
    final client = _client;
    if (_isIphone && client != null) await _settings.unregister(client);
    client?.close();
    if (!mounted) return;
    setState(() {
      _client = null;
      _journalStore = null;
      _selectedTab = WorkspaceTab.reminders;
      _pushReady = false;
      _error = null;
    });
  }

  JournalStore _createJournalStore() {
    final client = _client;
    final endpoint = client?.endpoint ?? Uri.tryParse(_endpoint.text.trim());
    if (endpoint == null ||
        !endpoint.hasAuthority ||
        (endpoint.scheme != 'https' && endpoint.scheme != 'http')) {
      throw const DaynoteException('请输入已登录过的服务地址。');
    }
    final file = JournalStore.fileFor(endpoint, _username.text.trim());
    if (client == null && !file.existsSync()) {
      throw const DaynoteException('此账户还没有本机日记。请先联网登录并打开日记。');
    }
    try {
      file.parent.createSync(recursive: true);
      return JournalStore(file.path);
    } on Exception {
      throw const DaynoteException('无法打开本机日记文件，请检查存储位置。');
    }
  }

  Future<void> _openLocalJournal() async {
    final store = _createJournalStore();
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => JournalPage(store: store)));
  }

  Future<void> _selectTab(WorkspaceTab tab) async {
    if (tab == _selectedTab) return;
    if (tab == WorkspaceTab.journal) _journalStore ??= _createJournalStore();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _selectedTab = tab);
  }

  void _setCompleted(Memo memo, bool completed) {
    final client = _client;
    if (client == null) return;
    unawaited(_run(() => client.setMemoCompleted(memo, completed)));
  }

  Future<void> _enablePush({required bool prompt}) async {
    final client = _client;
    if (client == null) return;
    final allowed = await _settings.checkPermission(prompt: prompt);
    if (allowed) {
      final registered = await _settings.registerIfReady(client);
      if (mounted) setState(() => _pushReady = registered);
    } else {
      await _settings.unregister(client);
      if (prompt && mounted) {
        setState(() => _error = '请在 iPhone 设置中允许「日记与备忘」发送通知。');
      }
    }
  }

  void _onPushEvent(String event) {
    if (!mounted) return;
    if (event == 'registrationChanged') _pushEvent = true;
    if (event == 'memoOpened') _openMemoEvent = true;
    if (event == 'registrationFailed' && _client != null) {
      setState(() => _error = 'iPhone 注册推送失败，请核对应用签名和通知设置。');
    }
    _drainPushEvents();
  }

  void _drainPushEvents() {
    final client = _client;
    if (client == null || _busy || (!_pushEvent && !_openMemoEvent)) return;
    unawaited(
      _run(() async {
        if (_pushEvent) {
          _pushEvent = false;
          final registered = await _settings.registerIfReady(client);
          if (mounted) setState(() => _pushReady = registered);
        }
        if (_openMemoEvent) {
          _openMemoEvent = false;
          final id = await _settings.takeOpenedMemo();
          if (id == null) return;
          await client.refresh();
          final memo = client.memos.where((item) => item.id == id).firstOrNull;
          if (!mounted) return;
          if (memo == null) {
            setState(() => _error = '这项备忘已删除或不可用。');
            return;
          }
          setState(() => _selectedTab = WorkspaceTab.reminders);
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(memo.title),
              content: Text(
                memo.dueAt == null
                    ? '未设置时间'
                    : _formatDate(context, memo.dueAt!),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('关闭'),
                ),
              ],
            ),
          );
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = _client;
    return Scaffold(
      appBar: AppBar(
        title: const Text('日记与备忘'),
        actions: [
          if (client != null)
            IconButton(
              tooltip: '同步提醒',
              icon: const Icon(Icons.sync),
              onPressed: _busy ? null : () => _run(client.refresh),
            ),
          if (client != null)
            IconButton(
              tooltip: '退出登录',
              icon: const Icon(Icons.logout),
              onPressed: _busy ? null : () => _run(_signOut),
            ),
        ],
      ),
      body: SafeArea(
        child: client == null
            ? _centeredList(460, [..._status(), ..._signInFields()])
            : Column(
                children: [
                  ..._status(),
                  Expanded(
                    child: WorkspaceNavigation(
                      selected: _selectedTab,
                      bottomNavigation:
                          _isIphone ||
                          defaultTargetPlatform == TargetPlatform.android,
                      onSelected: (tab) => _run(() => _selectTab(tab)),
                      journal: _journalStore == null
                          ? const SizedBox.shrink()
                          : JournalPage(
                              store: _journalStore!,
                              client: client,
                              embedded: true,
                              showReminders: true,
                              reminders: client.memos,
                              onToggleReminder: _busy || client.hasPendingEdit
                                  ? null
                                  : _setCompleted,
                            ),
                      reminders: _centeredList(760, _memoList(context, client)),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  List<Widget> _status() => [
    if (_busy) const LinearProgressIndicator(),
    if (_error case final error?)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 22),
        child: Text(
          error,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
  ];

  Widget _centeredList(double width, List<Widget> children) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 28, 22, 48),
        children: children,
      ),
    ),
  );

  List<Widget> _signInFields() => [
    Text('登录私人账户', style: Theme.of(context).textTheme.headlineSmall),
    const SizedBox(height: 22),
    TextField(
      controller: _endpoint,
      enabled: !_busy,
      keyboardType: TextInputType.url,
      decoration: const InputDecoration(labelText: '服务地址'),
    ),
    const SizedBox(height: 14),
    TextField(
      controller: _username,
      enabled: !_busy,
      decoration: const InputDecoration(labelText: '用户名'),
    ),
    const SizedBox(height: 14),
    TextField(
      controller: _password,
      enabled: !_busy,
      obscureText: true,
      decoration: const InputDecoration(labelText: '密码'),
      onSubmitted: (_) => _run(_signIn),
    ),
    const SizedBox(height: 18),
    FilledButton(
      onPressed: _busy ? null : () => _run(_signIn),
      child: const Text('登录'),
    ),
    TextButton(
      onPressed: _busy ? null : () => _run(_openLocalJournal),
      child: const Text('打开本机日记'),
    ),
  ];

  List<Widget> _memoList(BuildContext context, DaynoteClient client) {
    final editDisabled = _busy || client.hasPendingEdit;
    return [
      Wrap(
        spacing: 20,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('提醒', style: Theme.of(context).textTheme.headlineMedium),
          FilledButton.icon(
            onPressed: editDisabled ? null : () => _edit(client),
            icon: const Icon(Icons.add),
            label: const Text('新建备忘'),
          ),
        ],
      ),
      const SizedBox(height: 18),
      if (_isIphone && !_pushReady)
        TextButton(
          onPressed: _busy ? null : () => _run(() => _enablePush(prompt: true)),
          child: const Text('开启 iPhone 提醒'),
        ),
      if (client.hasPendingEdit)
        TextButton(
          onPressed: _busy ? null : () => _run(client.retryEdit),
          child: const Text('重试同步修改'),
        ),
      if (client.memos.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 28),
          child: Text('暂无备忘'),
        ),
      for (final memo in client.memos)
        Card(
          child: ListTile(
            leading: Semantics(
              label: '${memo.title}的完成状态',
              child: Checkbox(
                value: memo.isCompleted,
                onChanged: editDisabled
                    ? null
                    : (value) => _setCompleted(memo, value == true),
              ),
            ),
            title: Text(
              memo.title,
              style: memo.isCompleted
                  ? const TextStyle(decoration: TextDecoration.lineThrough)
                  : null,
            ),
            subtitle: Text(
              memo.dueAt == null ? '未设置时间' : _formatDate(context, memo.dueAt!),
            ),
            onTap: editDisabled ? null : () => _edit(client, memo),
            trailing: IconButton(
              tooltip: '删除备忘',
              icon: const Icon(Icons.delete_outline),
              onPressed: editDisabled
                  ? null
                  : () => _confirmDelete(client, memo),
            ),
          ),
        ),
    ];
  }

  Future<void> _edit(DaynoteClient client, [Memo? memo]) async {
    final draft = await showDialog<MemoDraft>(
      context: context,
      builder: (context) => MemoEditor(memo),
    );
    if (draft == null || !mounted) return;
    await _run(
      () => client.saveMemo(
        title: draft.title,
        dueAt: draft.dueAt,
        existing: memo,
        timeZone:
            memo?.timeZone ??
            const String.fromEnvironment(
              'DAYNOTE_TIME_ZONE',
              defaultValue: 'UTC',
            ),
      ),
    );
  }

  Future<void> _confirmDelete(DaynoteClient client, Memo memo) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除备忘？'),
        content: Text(memo.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _run(() => client.deleteMemo(memo));
  }
}

class MemoDraft {
  const MemoDraft(this.title, this.dueAt);

  final String title;
  final DateTime? dueAt;
}

class MemoEditor extends StatefulWidget {
  const MemoEditor(this.memo, {super.key});

  final Memo? memo;

  @override
  State<MemoEditor> createState() => _MemoEditorState();
}

class _MemoEditorState extends State<MemoEditor> {
  late final TextEditingController _title = TextEditingController(
    text: widget.memo?.title,
  );
  late DateTime? _date = widget.memo?.dueAt?.toLocal();
  late TimeOfDay? _time = _date == null ? null : TimeOfDay.fromDateTime(_date!);

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _selectDate() async {
    final first = DateTime(1970);
    final last = DateTime(2100, 12, 31);
    final initial = _date ?? DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first)
          ? first
          : (initial.isAfter(last) ? last : initial),
      firstDate: first,
      lastDate: last,
      cancelText: '取消',
      confirmText: '确定',
    );
    if (date == null || !mounted) return;
    setState(() {
      _time ??= _suggestedTime(date);
      _date = date;
    });
  }

  TimeOfDay _suggestedTime(DateTime date) {
    final now = DateTime.now();
    if (!DateUtils.isSameDay(date, now)) {
      return const TimeOfDay(hour: 9, minute: 0);
    }
    final next = now.add(const Duration(minutes: 1));
    return DateUtils.isSameDay(next, date)
        ? TimeOfDay.fromDateTime(next)
        : const TimeOfDay(hour: 23, minute: 59);
  }

  void _save() {
    final date = _date;
    final time = _time;
    final dueAt = date == null || time == null
        ? null
        : DateTime(date.year, date.month, date.day, time.hour, time.minute);
    Navigator.pop(context, MemoDraft(_title.text.trim(), dueAt));
  }

  @override
  Widget build(BuildContext context) {
    final date = _date;
    final time = _time;
    return AlertDialog(
      title: Text(widget.memo == null ? '新建备忘' : '编辑备忘'),
      scrollable: true,
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              onChanged: (_) => setState(() {}),
              maxLength: 1000,
              decoration: const InputDecoration(labelText: '要记住的事'),
            ),
            OutlinedButton.icon(
              onPressed: _selectDate,
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text(
                date == null
                    ? '选择提醒日期'
                    : '日期 ${MaterialLocalizations.of(context).formatShortDate(date)}',
              ),
            ),
            if (date != null && time != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _TimeWheel(
                      label: '小时',
                      wheelKey: const Key('memo-reminder-hour'),
                      count: 24,
                      value: time.hour,
                      onChanged: (hour) =>
                          _time = TimeOfDay(hour: hour, minute: _time!.minute),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _TimeWheel(
                      label: '分钟',
                      wheelKey: const Key('memo-reminder-minute'),
                      count: 60,
                      value: time.minute,
                      onChanged: (minute) =>
                          _time = TimeOfDay(hour: _time!.hour, minute: minute),
                    ),
                  ),
                ],
              ),
              TextButton(
                onPressed: () => setState(() {
                  _date = null;
                  _time = null;
                }),
                child: const Text('清除提醒'),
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
          onPressed: _title.text.trim().isEmpty ? null : _save,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _TimeWheel extends StatefulWidget {
  const _TimeWheel({
    required this.label,
    required this.wheelKey,
    required this.count,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final Key wheelKey;
  final int count;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_TimeWheel> createState() => _TimeWheelState();
}

class _TimeWheelState extends State<_TimeWheel> {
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

String _formatDate(BuildContext context, DateTime value) {
  final local = value.toLocal();
  final date = MaterialLocalizations.of(context).formatShortDate(local);
  return '$date  ${_formatTime(local)}';
}

String _formatTime(DateTime local) {
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}
