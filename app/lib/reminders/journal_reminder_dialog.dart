import 'package:material_ui/material_ui.dart';

import '../sync/offline_queue.dart';
import 'time_wheel.dart';

class JournalReminderDialog extends StatefulWidget {
  const JournalReminderDialog(this.preference, {super.key});

  final JournalReminderPreference preference;

  @override
  State<JournalReminderDialog> createState() => _JournalReminderDialogState();
}

class _JournalReminderDialogState extends State<JournalReminderDialog> {
  late bool _enabled = widget.preference.enabled;
  late int _hour = widget.preference.minutes ~/ 60;
  late int _minute = widget.preference.minutes % 60;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('日记提醒设置'),
    scrollable: true,
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('每日写日记提醒'),
            value: _enabled,
            onChanged: (value) => setState(() => _enabled = value),
          ),
          if (_enabled) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TimeWheel(
                    label: '小时',
                    wheelKey: const Key('journal-reminder-hour'),
                    count: 24,
                    value: _hour,
                    onChanged: (value) => _hour = value,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TimeWheel(
                    label: '分钟',
                    wheelKey: const Key('journal-reminder-minute'),
                    count: 60,
                    value: _minute,
                    onChanged: (value) => _minute = value,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('按电脑本地时间提醒。保持 Daynote 运行，当天写完后会跳过。'),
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
        onPressed: () => Navigator.pop<JournalReminderPreference>(context, (
          enabled: _enabled,
          minutes: _hour * 60 + _minute,
        )),
        child: const Text('保存'),
      ),
    ],
  );
}
