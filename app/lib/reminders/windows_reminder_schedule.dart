import 'dart:async';

import '../sync/api.dart';

class WindowsReminderSchedule {
  WindowsReminderSchedule({
    required this.show,
    required this.dismiss,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _startedAt = _clock();
  }

  static const _grace = Duration(minutes: 10);
  static const _checkInterval = Duration(seconds: 30);

  final void Function(String) show;
  final void Function(String) dismiss;
  final DateTime Function() _clock;
  late final DateTime _startedAt;
  final _shown = <String, DateTime>{};
  final _delivered = <(String, DateTime)>{};
  var _active = <String, DateTime>{};
  Timer? _timer;

  void update(Iterable<Memo> memos) {
    _active = {
      for (final memo in memos)
        if (memo.status == 'active' && memo.dueAt != null)
          memo.id: memo.dueAt!.toUtc(),
    };
    _shown.removeWhere((id, due) {
      if (_active[id] == due) return false;
      dismiss(id);
      return true;
    });
    _checkDue();
  }

  void _checkDue() {
    _timer?.cancel();
    final now = _clock();
    Duration? next;
    for (final entry in _active.entries) {
      final due = entry.value;
      final occurrence = (entry.key, due);
      if (_delivered.contains(occurrence) || due.isBefore(_startedAt)) continue;
      final remaining = due.difference(now);
      if (remaining > Duration.zero) {
        if (next == null || remaining < next) next = remaining;
      } else if (remaining >= -_grace) {
        _shown[entry.key] = due;
        _delivered.add(occurrence);
        show(entry.key);
      }
    }
    if (next != null) {
      _timer = Timer(next < _checkInterval ? next : _checkInterval, _checkDue);
    }
  }

  void dispose() => _timer?.cancel();
}
