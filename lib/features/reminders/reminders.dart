import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/format.dart';
import '../../data/database.dart';

/// Choices offered in the UI. Minutes before the start; 0 = at start time.
const remindBeforeChoices = [0, 5, 10, 15, 30, 60];

/// Repeat intervals offered in the UI, in minutes.
const remindEveryChoices = [5, 10, 15, 30];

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

class DueReminder {
  const DueReminder(this.task, this.minutesBefore);

  final Task task;
  final int minutesBefore;

  DateTime get start => task.plannedStart!;
  DateTime get at => start.subtract(Duration(minutes: minutesBefore));

  /// Stable id, so the same reminder replaces rather than duplicates.
  int get notificationId => (task.id * 1500 + minutesBefore) & 0x7fffffff;

  String get title => minutesBefore == 0
      ? '${task.title} starts now'
      : '${task.title} starts in ${_minutes(minutesBefore)}';

  String get body {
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
    for (final m in reminderOffsets(t.remindBefore, t.remindEvery)) {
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
          debugPrint('Reminder failed: $e');
        }
      }
    } catch (e) {
      debugPrint('Reminder check failed: $e');
    } finally {
      _busy = false;
    }
  }
}
