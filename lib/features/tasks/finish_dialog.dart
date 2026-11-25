import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../data/database.dart';
import '../../data/providers.dart';

/// Asks when [task] was actually finished (it may have been earlier than
/// now) and marks it done at that time.
Future<void> markTaskDone(BuildContext context, WidgetRef ref, Task task) async {
  final at = await showDialog<DateTime>(
    context: context,
    builder: (_) => FinishTimeDialog(task: task),
  );
  if (at != null) await ref.read(databaseProvider).setTaskDone(task.id, true, at: at);
}

class FinishTimeDialog extends StatefulWidget {
  const FinishTimeDialog({super.key, required this.task});

  final Task task;

  @override
  State<FinishTimeDialog> createState() => _FinishTimeDialogState();
}

class _FinishTimeDialogState extends State<FinishTimeDialog> {
  late DateTime _at = widget.task.completedAt ?? DateTime.now();

  Future<void> _pick() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _at,
      firstDate: DateTime(2000),
      lastDate: now,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
    if (time == null) return;
    final picked = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    setState(() => _at = picked.isAfter(now) ? now : picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final plannedEnd = widget.task.plannedEnd;
    final editing = widget.task.completedAt != null;

    return AlertDialog(
      // Scrolls instead of overflowing when the phone keyboard is open.
      scrollable: true,
      title: Text(editing ? 'Change finish time' : 'When did you finish?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.task.title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.check_circle_outline),
              title: Text(formatWhen(_at)),
              subtitle: Text(formatDate(_at)),
              trailing: IconButton(
                  tooltip: 'Pick date and time',
                  icon: const Icon(Icons.edit_calendar_outlined),
                  onPressed: _pick),
              onTap: _pick,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ActionChip(label: const Text('Just now'), onPressed: () => setState(() => _at = now)),
                for (final (label, d) in const [
                  ('15 min ago', Duration(minutes: 15)),
                  ('1 h ago', Duration(hours: 1)),
                ])
                  ActionChip(
                      label: Text(label), onPressed: () => setState(() => _at = now.subtract(d))),
                if (plannedEnd != null && plannedEnd.isBefore(now))
                  ActionChip(
                    label: Text('At planned end (${formatTime(plannedEnd)})'),
                    onPressed: () => setState(() => _at = plannedEnd),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, _at),
          child: Text(editing ? 'Save' : 'Mark done'),
        ),
      ],
    );
  }
}
