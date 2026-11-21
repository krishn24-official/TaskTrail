import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tasktrail/data/data_management.dart';
import 'package:tasktrail/data/database.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late DataManager dm;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tasktrail_test');
    db = AppDatabase(DatabaseConnection(NativeDatabase(File(p.join(tmp.path, 'db.sqlite'))),
        closeStreamsSynchronously: true));
    dm = DataManager(db);
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('backup then restore brings back the original data', () async {
    final a = await db.addTask('Keep me');
    final s = await db.startSession(a, at: DateTime(2026, 1, 1, 9));
    await db.stopSession(s, at: DateTime(2026, 1, 1, 10));
    await db.setPauseReason(s, 'Lunch');
    await db.addNote(s, 'hello', at: DateTime(2026, 1, 1, 9, 30));

    final backup = p.join(tmp.path, 'backup.sqlite');
    await dm.backupTo(backup);
    expect(File(backup).existsSync(), isTrue);

    await db.deleteTask(a);
    await db.addTask('Added after backup');

    await dm.restoreFrom(backup, safetyCopyPath: p.join(tmp.path, 'safety.sqlite'));
    final tasks = await db.select(db.tasks).get();
    expect(tasks.map((t) => t.title), ['Keep me']);
    final session = (await db.select(db.sessions).get()).single;
    expect(session.pauseReason, 'Lunch');
    expect((await db.select(db.sessionNotes).get()).single.body, 'hello');
    expect(File(p.join(tmp.path, 'safety.sqlite')).existsSync(), isTrue);
  });

  test('restore rejects a file that is not a backup', () async {
    final other = p.join(tmp.path, 'other.sqlite');
    final o = NativeDatabase(File(other));
    final odb = AppDatabase(DatabaseConnection(o));
    await odb.customStatement('DROP TABLE sessions');
    await odb.close();
    await db.addTask('Mine');
    expect(dm.restoreFrom(other, safetyCopyPath: p.join(tmp.path, 's.sqlite')),
        throwsA(isA<FormatException>()));
    expect((await db.select(db.tasks).get()).single.title, 'Mine');
  });

  test('csv export writes escaped files', () async {
    final a = await db.addTask('Report, "final"');
    await db.addTask('=SUM(A1)');
    final s = await db.startSession(a, at: DateTime(2026, 1, 1, 9));
    await db.stopSession(s, at: DateTime(2026, 1, 1, 10));
    await db.setTaskDone(a, true, at: DateTime(2026, 1, 1, 10));
    await db.startUsageSegment('code.exe', 'secret.txt', DateTime(2026, 1, 1, 23, 30));
    final seg = (await db.select(db.appUsageSegments).get()).single;
    await db.setUsageSegmentEnd(seg.id, DateTime(2026, 1, 2, 0, 30));

    await db.addNote(s, 'see https://example.com/a?b=1.', at: DateTime(2026, 1, 1, 9, 15));
    final r = await dm.export(tmp.path, completedOnly: true, includeRawTables: true);
    expect(r.files, [
      'task_report.csv', 'task_report.html', 'my_notes.csv', 'my_notes.html',
      'tasks.csv', 'sessions.csv', 'notes.csv', 'daily_activity.csv',
    ]);

    // Combined report: task row, then its session, then the note.
    final report = File(p.join(r.folder, 'task_report.csv')).readAsLinesSync();
    expect(report[1], contains(',Task,'));
    expect(report[2], contains(',Session 1,'));
    expect(report[3], contains(',Note,'));
    expect(report[3], contains('+00:15:00'));
    final html = File(p.join(r.folder, 'task_report.html')).readAsStringSync();
    expect(html, contains('Report, &quot;final&quot;'));
    expect(html, contains('<a href="https://example.com/a?b=1"'));
    expect(html, isNot(contains('SUM(A1)'))); // completed only

    final tasksCsv = File(p.join(r.folder, 'tasks.csv')).readAsStringSync();
    expect(tasksCsv, contains('"Report, ""final"""'));
    expect(tasksCsv, isNot(contains('SUM')));
    expect(tasksCsv, contains('01:00:00'));
    final daily = File(p.join(r.folder, 'daily_activity.csv')).readAsLinesSync();
    expect(daily.where((l) => l.contains('code.exe')).length, 2); // split at midnight
    expect(File(p.join(r.folder, 'daily_activity.csv')).readAsStringSync(),
        isNot(contains('secret')));

    final withTitles = await dm.export(tmp.path, includeWindowTitles: true,
        now: DateTime(2030));
    expect(withTitles.files, [
      'task_report.csv', 'task_report.html', 'my_notes.csv', 'my_notes.html',
      'daily_activity.csv', 'app_activity_detail.csv',
    ]);
    final all = File(p.join(withTitles.folder, 'task_report.html')).readAsStringSync();
    expect(all, contains('=SUM(A1)'));
  });

  test('clean-up summarises activity and deletes only old completed tasks', () async {
    Future<void> seg(String app, DateTime start, Duration d) async {
      await db.startUsageSegment(app, 'title', start);
      final id = (await db.select(db.appUsageSegments).get()).last.id;
      await db.setUsageSegmentEnd(id, start.add(d));
    }

    await seg('chrome.exe', DateTime(2026, 1, 1, 9), const Duration(minutes: 30));
    await seg('chrome.exe', DateTime(2026, 1, 1, 11), const Duration(minutes: 15));
    await seg('code.exe', DateTime(2026, 3, 1, 9), const Duration(minutes: 10));

    final oldDone = await db.addTask('old done');
    await db.setTaskDone(oldDone, true, at: DateTime(2026, 1, 5));
    final newDone = await db.addTask('new done');
    await db.setTaskDone(newDone, true, at: DateTime(2026, 3, 5));
    await db.addTask('still to do');

    final o = CleanupOptions(
        before: DateTime(2026, 2, 1), summariseActivity: true, deleteCompletedTasks: true);
    final preview = await dm.previewCleanup(o);
    expect(preview.activityRecords, 2);
    expect(preview.tasks, 1);

    await dm.cleanup(o);
    final daily = await db.select(db.dailyAppUsages).get();
    expect(daily.single.appName, 'chrome.exe');
    expect(daily.single.seconds, 45 * 60);
    expect(daily.single.day, DateTime(2026, 1, 1));
    expect((await db.select(db.appUsageSegments).get()).single.appName, 'code.exe');
    expect((await db.select(db.tasks).get()).map((t) => t.title).toSet(),
        {'new done', 'still to do'});

    await dm.cleanup(CleanupOptions(before: DateTime(2026, 2, 1), deleteActivity: true));
    expect(await db.select(db.dailyAppUsages).get(), isEmpty);
  });

  test('storage stats', () async {
    await db.addTask('A');
    final stats = await dm.stats();
    expect(stats.activeTasks, 1);
    expect(stats.bytes, greaterThan(0));
  });
}
