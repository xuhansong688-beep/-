import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../sync/api.dart';
import 'plan_page.dart';

class ReviewPage extends StatefulWidget {
  const ReviewPage({
    required this.client,
    required this.journalId,
    required this.journalDate,
    super.key,
  });

  final DaynoteClient client;
  final String journalId;
  final DateTime journalDate;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  static const _tones = {
    'brother': '知心兄弟',
    'elder': '长辈',
    'teacher': '老师',
    'partner': '爱人',
  };
  final _input = TextEditingController();
  final _startOperations = <String, String>{};
  Map<String, dynamic>? _settings;
  Map<String, dynamic>? _review;
  String _tone = 'brother';
  String? _messageOperation;
  String? _pendingText;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run(_load));
  }

  @override
  void dispose() {
    _input.dispose();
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
      if (mounted) {
        if (error.status == 403) _review = null;
        _error = switch (error.status) {
          502 => 'AI 服务暂时没能回复，请稍后重试。日记已保存。',
          503 => 'AI 服务尚未配置，日记已保存。',
          403 => '需要重新确认 AI 服务的授权，请重新加载。',
          _ => error.message,
        };
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    final settings = await widget.client.reviewSettings();
    if (!mounted) return;
    _settings = settings;
    final preferred = settings['tone'];
    if (_tones.containsKey(preferred)) _tone = preferred as String;
    if (settings['configured'] == true && settings['consent'] == true) {
      await _start();
    }
  }

  Future<void> _start() async {
    final operation = _startOperations.putIfAbsent(
      _tone,
      () => const Uuid().v4(),
    );
    final review = await widget.client.startReview(
      widget.journalId,
      _tone,
      operation,
    );
    if (!mounted) return;
    _review = review;
    _messageOperation = null;
    _pendingText = null;
  }

  Future<void> _setConsent(bool consent) async {
    final provider = _settings?['provider'] as String?;
    if (provider == null) return;
    final settings = await widget.client.setReviewSettings(
      provider,
      _tone,
      consent: consent,
    );
    if (!mounted) return;
    _settings = settings;
    if (consent) {
      await _start();
    } else {
      _review = null;
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    final reviewId = _review?['review_id'] as String?;
    if (text.isEmpty || reviewId == null) return;
    if (text != _pendingText) {
      _pendingText = text;
      _messageOperation = const Uuid().v4();
    }
    final review = await widget.client.sendReviewMessage(
      reviewId,
      text,
      _messageOperation!,
    );
    if (!mounted) return;
    _review = review;
    _input.clear();
    _messageOperation = null;
    _pendingText = null;
  }

  void _openPlan(String reviewId, String provider) {
    final date = widget.journalDate;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PlanPage(
          client: widget.client,
          reviewId: reviewId,
          provider: provider,
          targetDate: DateTime(date.year, date.month, date.day + 1),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    final review = _review;
    final hasConsent = settings?['consent'] == true;
    final configured = settings?['configured'] == true;
    final messages =
        (review?['messages'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 复盘'),
        actions: [
          if (hasConsent)
            TextButton(
              onPressed: _busy ? null : () => _run(() => _setConsent(false)),
              child: const Text('撤回授权'),
            ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (_error case final error?) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(error),
                  ),
                  if (review == null)
                    TextButton(
                      onPressed: _busy ? null : () => _run(_load),
                      child: const Text('重试复盘'),
                    ),
                ],
                if (settings != null && !configured)
                  const Text('今天的日记已保存。配置 AI 服务后就可以开始复盘。'),
                if (configured) ...[
                  Row(
                    children: [
                      const Text('复盘语气'),
                      const SizedBox(width: 12),
                      DropdownButton<String>(
                        value: _tone,
                        onChanged: _busy
                            ? null
                            : (tone) => setState(() => _tone = tone ?? _tone),
                        items: [
                          for (final tone in _tones.entries)
                            DropdownMenuItem(
                              value: tone.key,
                              child: Text(tone.value),
                            ),
                        ],
                      ),
                    ],
                  ),
                  if (!hasConsent) ...[
                    Text('复盘会把这篇日记、当天有时间的提醒和复盘对话发送给 ${settings!['provider']}。'),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _run(() => _setConsent(true)),
                      child: const Text('允许并开始'),
                    ),
                  ] else if (review != null) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _openPlan(
                                review['review_id'] as String,
                                settings!['provider'] as String,
                              ),
                        icon: const Icon(Icons.event_note_outlined),
                        label: const Text('明日计划'),
                      ),
                    ),
                    if (review['tone'] != _tone)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() => _setConsent(true)),
                        child: const Text('用此语气复盘'),
                      ),
                    for (final message in messages)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(message['role'] == 'assistant' ? 'AI' : '我'),
                              const SizedBox(height: 6),
                              SelectableText(message['text'] as String),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 18),
                    TextField(
                      controller: _input,
                      enabled: !_busy,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 4000,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: '想接着聊什么'),
                    ),
                    FilledButton(
                      onPressed: _busy || _input.text.trim().isEmpty
                          ? null
                          : () => _run(_send),
                      child: const Text('发送'),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
