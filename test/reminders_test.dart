import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasktrail/data/database.dart';
import 'package:tasktrail/features/reminders/reminders.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(DatabaseConnection(NativeDatabase.memory(),
        closeStreamsSynchronously: true));
  });
  tearDown(() => db.close());

  test('reminder offsets', () {
    expect(reminderOffsets(null, null), isEmpty);
    expect(reminderOffsets(5, null), [5]);
    expect(reminderOffsets(0, 5), [0]);
    expect(reminderOffsets(30, 5), [30, 25, 20, 15, 10, 5, 0]);
    expect(reminderOffsets(30, 15), [30, 15, 0]);
    expect(reminderOffsets(10, 30), [10]);
  });

  test('due reminders fall in the window and skip running tasks', () async {
    final start = DateTime(2026, 1, 1, 10);
    final a = await db.addTask('A',
        schedule: TaskSchedule(start: start, remindBefore: 30, remindEvery: 5));
    final b = await db.addTask('B',
        schedule: TaskSchedule(start: start, remindBefore: 5));
    final tasks = await db.tasksWithReminders();

    final due = dueReminders(tasks, DateTime(2026, 1, 1, 9, 40), DateTime(2026, 1, 1, 9, 55));
    expect(due.map((r) => (r.task.id, r.minutesBefore)),
        [(a, 15), (a, 10), (a, 5), (b, 5)]);

    final whileRunning = dueReminders(
        tasks, DateTime(2026, 1, 1, 9, 40), DateTime(2026, 1, 1, 9, 55),
        runningTaskId: a);
    expect(whileRunning.map((r) => r.task.id), [b]);
  });

  test('done tasks get no reminders', () async {
    final id = await db.addTask('A',
        schedule: TaskSchedule(start: DateTime(2030), remindBefore: 5));
    await db.setTaskDone(id, true);
    expect(await db.tasksWithReminders(), isEmpty);
  });

  test('finishing at an earlier time ends the running session then', () async {
    final id = await db.addTask('A');
    final s = await db.startSession(id, at: DateTime(2026, 1, 1, 9));
    final finished = DateTime(2026, 1, 1, 11);
    await db.setTaskDone(id, true, at: finished);
    final task = await db.watchTask(id).first;
    expect(task!.completedAt, finished);
    expect((await db.watchSession(s).first)!.endedAt, finished);
  });

  test('settings round-trip', () async {
    expect(await db.getSetting('x'), isNull);
    await db.setSetting('x', '1');
    await db.setSetting('x', '2');
    expect(await db.getSetting('x'), '2');
  });
}
