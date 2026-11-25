import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../reminders/reminders.dart';

const _kRemindBefore = 'default_remind_before';
const _kRemindEvery = 'default_remind_every';

/// Matches the limit on Tasks.title in the database.
const _maxTitle = 200;

/// Opens the new-task dialog. Returns the new task's id, or null.
Future<int?> showNewTaskDialog(BuildContext context, {String title = ''}) => showDialog<int>(
  context: context,
  builder: (_) => TaskFormDialog(initialTitle: title),
);

/// Opens the edit dialog for [task].
Future<void> showEditTaskDialog(BuildContext context, Task task) => showDialog<void>(
  context: context,
  builder: (_) => TaskFormDialog(task: task),
);

/// Create or edit a task: title, planned start/end and reminders.
class TaskFormDialog extends ConsumerStatefulWidget {
  const TaskFormDialog({super.key, this.task, this.initialTitle = ''});

  final Task? task;
  final String initialTitle;

  @override
  ConsumerState<TaskFormDialog> createState() => _TaskFormDialogState();
}

class _TaskFormDialogState extends ConsumerState<TaskFormDialog> {
  late final _title = TextEditingController(text: widget.task?.title ?? widget.initialTitle);
  late final _desc = TextEditingController(text: widget.task?.description ?? '');
  DateTime? _start;
  DateTime? _end;
  int? _before;
  int? _every;

  /// Date only, no start time (the user skipped the time).
  bool _allDay = false;

  /// All-day reminder time of day, in minutes after midnight; null = off.
  int? _remindAt = defaultAllDayReminderMinute;
  String? _error;
  bool _saving = false;

  bool get _editing => widget.task != null;

  @override
  void initState() {
    super.initState();
    final t = widget.task;
    if (t != null) {
      _start = t.plannedStart;
      _end = t.plannedEnd;
      _before = t.remindBefore;
      _every = t.remindEvery;
      _allDay = t.plannedAllDay;
      _remindAt = t.plannedAllDay ? t.remindAtMinute : defaultAllDayReminderMinute;
    } else {
      _start = _nextQuarterHour(DateTime.now());
      _before = 5;
      _loadDefaults();
    }
  }

  /// New tasks start with the reminder the user picked last time.
  Future<void> _loadDefaults() async {
    final db = ref.read(databaseProvider);
    final before = await db.getSetting(_kRemindBefore);
    final every = await db.getSetting(_kRemindEvery);
    if (!mounted || before == null) return;
    setState(() {
      _before = int.tryParse(before);
      _every = int.tryParse(every ?? '');
    });
  }

  static DateTime _nextQuarterHour(DateTime t) {
    final m = (t.minute ~/ 15 + 1) * 15;
    return DateTime(t.year, t.month, t.day, t.hour).add(Duration(minutes: m));
  }

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    super.dispose();
  }

  /// Picks a date, then a time. With [timeOptional], the time picker gets
  /// a "Skip time" button: skipping returns the date alone (all day).
  /// Returns null if the user cancelled.
  Future<({DateTime at, bool allDay})?> _pick(DateTime initial, {bool timeOptional = false}) async {
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      helpText: timeOptional ? 'Start time (optional)' : null,
      cancelText: timeOptional ? 'Skip time' : null,
    );
    if (time == null) {
      return timeOptional ? (at: DateTime(date.year, date.month, date.day), allDay: true) : null;
    }
    return (
      at: DateTime(date.year, date.month, date.day, time.hour, time.minute),
      allDay: false,
    );
  }

  Future<void> _pickReminderTime() async {
    final m = _remindAt ?? defaultAllDayReminderMinute;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
      helpText: 'Remind me at',
    );
    if (time != null) setState(() => _remindAt = time.hour * 60 + time.minute);
  }

  Future<void> _save() async {
    // Ignore a second click/Enter while the first save is still running.
    if (_saving) return;
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Give the task a name.');
      return;
    }
    if (!_allDay && _start != null && _end != null && !_end!.isAfter(_start!)) {
      setState(() => _error = 'Expected end must be after the start time.');
      return;
    }
    final allDay = _start != null && _allDay;
    final schedule = allDay
        ? TaskSchedule(start: _start, allDay: true, remindAtMinute: _remindAt)
        : TaskSchedule(
            start: _start,
            end: _start == null ? null : _end,
            remindBefore: _start == null ? null : _before,
            remindEvery: _start == null || _before == null || _before == 0 ? null : _every,
          );
    final db = ref.read(databaseProvider);
    final nav = Navigator.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_editing) {
        // One transaction: both parts are saved, or neither.
        await db.transaction(() async {
          await db.updateTask(widget.task!.id, title: title, description: _desc.text);
          await db.setSchedule(widget.task!.id, schedule);
        });
        nav.pop();
      } else {
        final id = await db.addTask(title, description: _desc.text, schedule: schedule);
        await db.setSetting(_kRemindBefore, '${_before ?? ''}');
        await db.setSetting(_kRemindEvery, '${_every ?? ''}');
        nav.pop(id);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save the task: ${describeError(e)}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final start = _start;
    final end = _end;
    final offsets = start == null ? const <int>[] : reminderOffsets(_before, _every);
    final repeatable = _before != null && _before! > 0;

    return AlertDialog(
      title: Text(_editing ? 'Edit task' : 'New task'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _title,
                autofocus: widget.initialTitle.isEmpty,
                maxLength: _maxTitle,
                decoration: const InputDecoration(labelText: 'Title'),
                onSubmitted: (_) => _save(),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _desc,
                minLines: 1,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Description (optional)'),
              ),
              const SizedBox(height: 20),
              _DateTimeRow(
                icon: Icons.play_circle_outline,
                label: _allDay ? 'Planned day' : 'Start time',
                value: start,
                allDay: _allDay,
                emptyText: 'Not scheduled',
                onPick: () async {
                  final picked = await _pick(
                    start ?? _nextQuarterHour(DateTime.now()),
                    timeOptional: true,
                  );
                  if (picked == null) return;
                  setState(() {
                    _start = picked.at;
                    _allDay = picked.allDay;
                    if (_allDay) _end = null;
                  });
                },
                onClear: () => setState(() {
                  _start = null;
                  _end = null;
                  _allDay = false;
                }),
              ),
              if (start != null && _allDay) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.notifications_outlined),
                  minLeadingWidth: 24,
                  title: const Text('Remind me'),
                  subtitle: Text(_remindAt == null
                      ? 'No reminder'
                      : 'At ${formatMinuteOfDay(_remindAt!)} on ${formatDay(start)}'),
                  onTap: _pickReminderTime,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Change time',
                        icon: const Icon(Icons.schedule),
                        onPressed: _pickReminderTime,
                      ),
                      if (_remindAt != null)
                        IconButton(
                          tooltip: 'No reminder',
                          icon: const Icon(Icons.notifications_off_outlined),
                          onPressed: () => setState(() => _remindAt = null),
                        ),
                    ],
                  ),
                ),
              ],
              if (start != null && !_allDay) ...[
                _DateTimeRow(
                  icon: Icons.flag_outlined,
                  label: 'Expected end (optional)',
                  value: end,
                  emptyText: 'No end time',
                  onPick: () async {
                    final t = await _pick(end ?? start.add(const Duration(hours: 1)));
                    if (t != null) setState(() => _end = t.at);
                  },
                  onClear: () => setState(() => _end = null),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 40),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final (label, d) in const [
                        ('+30 min', Duration(minutes: 30)),
                        ('+1 h', Duration(hours: 1)),
                        ('+2 h', Duration(hours: 2)),
                        ('+4 h', Duration(hours: 4)),
                      ])
                        ActionChip(
                          label: Text(label),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => _end = start.add(d)),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, c) {
                    // Side by side when there's room; stacked on phones.
                    final narrow = c.maxWidth < 420;
                    final remind = DropdownButtonFormField<int?>(
                      isExpanded: true,
                      key: ValueKey(('before', _before)),
                      initialValue: _before,
                      decoration: const InputDecoration(labelText: 'Remind me', isDense: true),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('No reminder')),
                        for (final m in remindBeforeChoices)
                          DropdownMenuItem(
                            value: m,
                            child: Text(m == 0 ? 'At start time' : '$m min before'),
                          ),
                      ],
                      onChanged: (v) => setState(() {
                        _before = v;
                        if (v == null || v == 0 || (_every != null && _every! > v)) _every = null;
                      }),
                    );
                    final repeat = DropdownButtonFormField<int?>(
                      isExpanded: true,
                      key: ValueKey(('every', _before, _every)),
                      initialValue: repeatable ? _every : null,
                      decoration: const InputDecoration(labelText: 'Repeat', isDense: true),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('Just once')),
                        if (repeatable)
                          for (final m in remindEveryChoices.where((m) => m <= _before!))
                            DropdownMenuItem(value: m, child: Text('Every $m min')),
                      ],
                      onChanged: repeatable ? (v) => setState(() => _every = v) : null,
                    );
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Icon(Icons.notifications_outlined),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: narrow
                              ? Column(children: [remind, const SizedBox(height: 8), repeat])
                              : Row(
                                  children: [
                                    Expanded(child: remind),
                                    const SizedBox(width: 12),
                                    Expanded(child: repeat),
                                  ],
                                ),
                        ),
                      ],
                    );
                  },
                ),
                if (offsets.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 40, top: 8),
                    child: Text(_preview(start, offsets), style: muted),
                  ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_editing ? 'Save' : 'Add task'),
        ),
      ],
    );
  }

  String _preview(DateTime start, List<int> offsets) {
    final times = [for (final m in offsets) start.subtract(Duration(minutes: m))];
    final shown = times.length <= 4
        ? times.map(formatTime).join(', ')
        : '${times.take(2).map(formatTime).join(', ')}, …, ${formatTime(times.last)}';
    final n = times.length;
    // Android schedules reminders with the system; desktop needs the app
    // running (it can stay in the tray).
    final where = Platform.isAndroid ? '' : ' Shown while TaskTrail is running.';
    return 'Notification${n == 1 ? '' : 's'} at $shown${n > 1 ? ' ($n total)' : ''}.$where';
  }
}

class _DateTimeRow extends StatelessWidget {
  const _DateTimeRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.emptyText,
    required this.onPick,
    required this.onClear,
    this.allDay = false,
  });

  final bool allDay;
  final IconData icon;
  final String label;
  final DateTime? value;
  final String emptyText;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final v = value;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      minLeadingWidth: 24,
      title: Text(label),
      subtitle: Text(v == null
          ? emptyText
          : '${formatDate(v)} · ${allDay ? 'All day' : formatTime(v)}'),
      onTap: onPick,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Change',
            icon: const Icon(Icons.edit_calendar_outlined),
            onPressed: onPick,
          ),
          if (v != null)
            IconButton(tooltip: 'Clear', icon: const Icon(Icons.close), onPressed: onClear),
        ],
      ),
    );
  }
}
