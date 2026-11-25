import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../data/database.dart';

/// Choices offered in the UI. Minutes before the start; 0 = at start time.
const remindBeforeChoices = [0, 5, 10, 15, 30, 60];

/// Repeat intervals offered in the UI, in minutes.
const remindEveryChoices = [5, 10, 15, 30];

/// All-day tasks remind at this time of day unless the user picks another:
/// 6:00 AM in the device's own time zone.
const defaultAllDayReminderMinute = 6 * 60;

/// [DueReminder.minutesBefore] for an all-day task's time-of-day reminder.
const allDayReminder = -1;

/// Minutes before the start at which reminders fire, earliest first:
/// before 30, every 5 → [30, 25, 20, 15, 10, 5, 0]; before 5, once → [5].
List<int> reminderOffsets(int? before, int? every) {
  if (before == null || before < 0) return const [];
  if (every == null || every <= 0 || every > before) return [before];
  return [for (var m = before; m >= 0; m -= every) m];
}

/// "30 min before, every 5 min", "At start time", "Off".
String describeReminder(int? before, int? every) {
  if (before == null) return 'Off';
  final first = before == 0 ? 'At start time' : '${_minutes(before)} before';
  final offsets = reminderOffsets(before, every);
  if (offsets.length <= 1) return first;
  return '$first, every ${_minutes(every!)} until start';
}

String _minutes(int m) => m % 60 == 0 && m >= 60 ? '${m ~/ 60} h' : '$m min';

/// The reminder setting of [t] in words, e.g. "At 6:00 AM" for an all-day
/// task or "5 min before" for a timed one.
String describeTaskReminder(Task t) {
  if (t.plannedAllDay) {
    final m = t.remindAtMinute;
    return m == null ? 'Off' : 'At ${formatMinuteOfDay(m)}';
  }
  return describeReminder(t.remindBefore, t.remindEvery);
}

/// Whether [t] has any reminder set.
bool hasReminder(Task t) =>
    t.plannedStart != null && (t.plannedAllDay ? t.remindAtMinute != null : t.remindBefore != null);

/// "Planned Today 3:00 PM – 4:00 PM", "Planned Tomorrow (all day)".
String plannedLabel(Task t) {
  final start = t.plannedStart;
  if (start == null) return '';
  if (t.plannedAllDay) return 'Planned ${formatDay(start)} (all day)';
  final end = t.plannedEnd;
  if (end == null) return 'Planned ${formatWhen(start)}';
  final sameDay = startOfDay(end) == startOfDay(start);
  return 'Planned ${formatWhen(start)} – ${sameDay ? formatTime(end) : formatWhen(end)}';
}

class DueReminder {
  const DueReminder(this.task, this.minutesBefore);

  final Task task;

  /// Minutes before a timed task's start, or [allDayReminder].
  final int minutesBefore;

  bool get isAllDay => minutesBefore == allDayReminder;

  DateTime get start => task.plannedStart!;

  /// When it fires. All-day: the chosen time of day, in local time, on the
  /// planned day (built from the date, so it follows the device time zone).
  DateTime get at {
    if (isAllDay) {
      final m = task.remindAtMinute ?? defaultAllDayReminderMinute;
      return DateTime(start.year, start.month, start.day, m ~/ 60, m % 60);
    }
    return start.subtract(Duration(minutes: minutesBefore));
  }

  /// Stable id, so the same reminder replaces rather than duplicates.
  int get notificationId =>
      (task.id * 1500 + (isAllDay ? 1499 : minutesBefore)) & 0x7fffffff;

  String get title {
    if (isAllDay) return 'Today: ${task.title}';
    return minutesBefore == 0
        ? '${task.title} starts now'
        : '${task.title} starts in ${_minutes(minutesBefore)}';
  }

  String get body {
    if (isAllDay) return 'Planned for today';
    final end = task.plannedEnd;
    return end == null
        ? 'Planned start ${formatTime(start)}'
        : 'Planned ${formatTime(start)} – ${formatTime(end)}';
  }
}

/// Reminders that fall in (after, upTo]. Skips tasks that are done or
/// whose timer is already running.
List<DueReminder> dueReminders(
  Iterable<Task> tasks,
  DateTime after,
  DateTime upTo, {
  int? runningTaskId,
}) {
  final due = <DueReminder>[];
  for (final t in tasks) {
    if (t.status == TaskStatus.done || t.plannedStart == null || t.id == runningTaskId) {
      continue;
    }
    final offsets = t.plannedAllDay
        ? [if (t.remindAtMinute != null) allDayReminder]
        : reminderOffsets(t.remindBefore, t.remindEvery);
    for (final m in offsets) {
      final r = DueReminder(t, m);
      if (r.at.isAfter(after) && !r.at.isAfter(upTo)) due.add(r);
    }
  }
  due.sort((a, b) => a.at.compareTo(b.at));
  return due;
}

/// Checks for due reminders every few seconds while the app is open.
/// Everything happens on this device; nothing is sent anywhere.
class ReminderService {
  ReminderService({
    required this.db,
    required this.notify,
    this.interval = const Duration(seconds: 10),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final Future<void> Function(DueReminder reminder) notify;
  final Duration interval;
  final DateTime Function() _clock;

  Timer? _timer;
  bool _busy = false;
  late DateTime _lastCheck;

  void start() {
    // Small grace period so a reminder due just before launch still shows.
    _lastCheck = _clock().subtract(const Duration(minutes: 1));
    _timer = Timer.periodic(interval, (_) => check());
    check();
  }

  void stop() => _timer?.cancel();

  Future<void> check() async {
    if (_busy) return;
    _busy = true;
    try {
      final now = _clock();
      final tasks = await db.tasksWithReminders();
      final running = await db.runningSession();
      final due = dueReminders(tasks, _lastCheck, now, runningTaskId: running?.taskId);
      _lastCheck = now;
      for (final r in due) {
        try {
          await notify(r);
        } catch (e) {
          debugPrint('Reminder failed: ${describeError(e)}');
        }
      }
    } catch (e) {
      debugPrint('Reminder check failed: ${describeError(e)}');
    } finally {
      _busy = false;
    }
  }
}
