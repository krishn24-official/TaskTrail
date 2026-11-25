import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data_management.dart';
import 'database.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final dataManagerProvider = Provider<DataManager>(
  (ref) => DataManager(ref.watch(databaseProvider)),
);

/// Loaded when the Data tab opens; invalidate to refresh.
final storageStatsProvider = FutureProvider.autoDispose<StorageStats>(
  (ref) => ref.watch(dataManagerProvider).stats(),
);

/// Ticks once a second; watch only from small widgets that show a live
/// timer, never from a whole page.
final clockProvider = StreamProvider.autoDispose<DateTime>(
  (ref) => Stream.periodic(const Duration(seconds: 1), (_) => DateTime.now()),
);

/// Ticks every 30 seconds; for views that only need minute precision
/// (calendar blocks, the current-time line, "today" rolling over).
final minuteClockProvider = StreamProvider.autoDispose<DateTime>(
  (ref) => Stream.periodic(const Duration(seconds: 30), (_) => DateTime.now()),
);

final tasksProvider = StreamProvider<List<Task>>(
  (ref) => ref.watch(databaseProvider).watchTasks(),
);

final taskProvider = StreamProvider.autoDispose.family<Task?, int>(
  (ref, id) => ref.watch(databaseProvider).watchTask(id),
);

final taskTotalsProvider = StreamProvider<Map<int, Duration>>(
  (ref) => ref.watch(databaseProvider).watchTaskTotals(),
);

final runningSessionProvider = StreamProvider<Session?>(
  (ref) => ref.watch(databaseProvider).watchRunningSession(),
);

final sessionProvider = StreamProvider.autoDispose.family<Session?, int>(
  (ref, id) => ref.watch(databaseProvider).watchSession(id),
);

final sessionsForTaskProvider = StreamProvider.autoDispose.family<List<Session>, int>(
  (ref, taskId) => ref.watch(databaseProvider).watchSessionsForTask(taskId),
);

final sessionsBetweenProvider =
    StreamProvider.autoDispose.family<List<Session>, (DateTime, DateTime)>(
  (ref, range) =>
      ref.watch(databaseProvider).watchSessionsBetween(range.$1, range.$2),
);

final notesProvider = StreamProvider.autoDispose.family<List<SessionNote>, int>(
  (ref, sessionId) => ref.watch(databaseProvider).watchNotes(sessionId),
);

final usageBetweenProvider =
    StreamProvider.autoDispose.family<List<AppUsageSegment>, (DateTime, DateTime)>(
  (ref, range) =>
      ref.watch(databaseProvider).watchUsageBetween(range.$1, range.$2),
);

final dailyUsageBetweenProvider =
    StreamProvider.autoDispose.family<List<DailyAppUsage>, (DateTime, DateTime)>(
  (ref, range) =>
      ref.watch(databaseProvider).watchDailyUsageBetween(range.$1, range.$2),
);

final userNotesProvider = StreamProvider<List<UserNote>>(
  (ref) => ref.watch(databaseProvider).watchUserNotes(),
);

final userNoteProvider = StreamProvider.autoDispose.family<UserNote?, int>(
  (ref, id) => ref.watch(databaseProvider).watchUserNote(id),
);

final userNotesForTaskProvider = StreamProvider.autoDispose.family<List<UserNote>, int>(
  (ref, taskId) => ref.watch(databaseProvider).watchUserNotesForTask(taskId),
);

/// The note to show. Selecting is a command ("open this note"), so selecting
/// the already-selected note notifies again, e.g. to bring its tab forward.
class SelectedNote extends Notifier<int?> {
  @override
  int? build() => null;

  @override
  bool updateShouldNotify(int? previous, int? next) => true;

  void select(int? id) => state = id;
}

final selectedNoteProvider = NotifierProvider<SelectedNote, int?>(SelectedNote.new);

/// The task to show. Like [SelectedNote], re-selecting the same task still
/// notifies: clicking a reminder for the open task must bring the window
/// back from the tray.
class SelectedTask extends Notifier<int?> {
  @override
  int? build() => null;

  @override
  bool updateShouldNotify(int? previous, int? next) => true;

  void select(int? id) => state = id;
}

final selectedTaskProvider =
    NotifierProvider<SelectedTask, int?>(SelectedTask.new);
