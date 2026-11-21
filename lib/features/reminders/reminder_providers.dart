import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import 'local_notifier.dart';
import 'reminders.dart';

/// Sends task reminders while the app is open. Clicking one opens the task.
final reminderServiceProvider = Provider<ReminderService>((ref) {
  final notifier = LocalNotifier(
    onTap: (taskId) => ref.read(selectedTaskProvider.notifier).select(taskId),
  );
  notifier.init();
  final service = ReminderService(db: ref.watch(databaseProvider), notify: notifier.show)
    ..start();
  ref.onDispose(service.stop);
  return service;
});
