import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../data/providers.dart';
import 'local_notifier.dart';
import 'reminders.dart';

/// How far ahead reminders are handed to Android. Later ones are scheduled
/// the next time TaskTrail is opened (Android limits pending alarms).
const androidScheduleWindow = Duration(days: 14);
const _maxScheduled = 100;

/// System notifications. Clicking one opens its task.
final localNotifierProvider = Provider<LocalNotifier>((ref) {
  final notifier = LocalNotifier(
    onTap: (taskId) => ref.read(selectedTaskProvider.notifier).select(taskId),
  );
  notifier.init();
  return notifier;
});

/// Task reminders.
///
/// - Android: scheduled with the system, so they arrive even when TaskTrail
///   is closed. Re-synced whenever tasks or the running timer change.
/// - Desktop: checked every few seconds while the app is open (it usually
///   keeps running in the tray). Returns the service there, null on Android.
final reminderServiceProvider = Provider<ReminderService?>((ref) {
  final notifier = ref.watch(localNotifierProvider);
  final db = ref.watch(databaseProvider);

  if (Platform.isAndroid) {
    Timer? debounce;
    Future<void> sync() async {
      try {
        final now = DateTime.now();
        final running = await db.runningSession();
        final upcoming = dueReminders(
          await db.tasksWithReminders(),
          now,
          now.add(androidScheduleWindow),
          runningTaskId: running?.taskId,
        ).take(_maxScheduled).toList();
        await notifier.syncScheduled(upcoming);
      } catch (e) {
        debugPrint('Scheduling reminders failed: ${describeError(e)}');
      }
    }

    void scheduleSync() {
      debounce?.cancel();
      debounce = Timer(const Duration(milliseconds: 800), sync);
    }

    ref.listen(tasksProvider, (_, _) => scheduleSync(), fireImmediately: true);
    ref.listen(runningSessionProvider, (_, _) => scheduleSync());
    ref.onDispose(() => debounce?.cancel());
    return null;
  }

  final service = ReminderService(db: db, notify: notifier.show)..start();
  ref.onDispose(service.stop);
  return service;
});
