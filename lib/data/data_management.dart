import 'dart:io';

import 'package:drift/drift.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../core/format.dart';
import 'database.dart';
import 'task_report.dart';

/// Tables in dependency order (parents first). Used by restore.
const _restoreTables = [
  'tasks',
  'user_notes',
  'sessions',
  'session_notes',
  'app_usage_segments',
  'daily_app_usages',
  'settings',
];

class StorageStats {
  const StorageStats({
    required this.bytes,
    required this.activeTasks,
    required this.doneTasks,
    required this.sessions,
    required this.notes,
    required this.activityRecords,
    required this.dailyTotals,
    required this.oldestActivity,
    required this.userNotes,
    required this.passwordNotes,
  });

  final int userNotes;
  final int passwordNotes;

  final int bytes;
  final int activeTasks;
  final int doneTasks;
  final int sessions;
  final int notes;
  final int activityRecords;
  final int dailyTotals;
  final DateTime? oldestActivity;
}

/// What a clean-up should remove. Everything is limited to data older than
/// [before]; active tasks and the running timer are never touched.
class CleanupOptions {
  const CleanupOptions({
    required this.before,
    this.summariseActivity = false,
    this.deleteActivity = false,
    this.deleteCompletedTasks = false,
  });

  final DateTime before;

  /// Replace detailed app activity with daily per-app totals.
  final bool summariseActivity;

  /// Delete app activity entirely, including daily totals.
  final bool deleteActivity;

  /// Delete tasks finished before [before], with their sessions and notes.
  final bool deleteCompletedTasks;

  bool get isEmpty => !summariseActivity && !deleteActivity && !deleteCompletedTasks;
}

class CleanupCounts {
  const CleanupCounts({
    this.activityRecords = 0,
    this.dailyTotals = 0,
    this.tasks = 0,
    this.sessions = 0,
  });

  final int activityRecords;
  final int dailyTotals;
  final int tasks;
  final int sessions;

  bool get isEmpty => activityRecords + dailyTotals + tasks == 0;
}

class CsvExportResult {
  const CsvExportResult(this.folder, this.files);

  final String folder;
  final List<String> files;
}

/// Backup, restore, CSV export and clean-up. Everything reads and writes
/// local files only; nothing leaves the device.
class DataManager {
  DataManager(this.db);

  final AppDatabase db;

  int _secs(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

  // ------------------------------------------------------------- stats

  /// Counts and size, read once. Not a live query on purpose: it scans
  /// every table, and the activity recorder writes every 15 seconds.
  Future<StorageStats> stats() => db.customSelect(
        'SELECT '
        '(SELECT COUNT(*) FROM tasks WHERE status = 0) AS active_tasks, '
        '(SELECT COUNT(*) FROM tasks WHERE status = 1) AS done_tasks, '
        '(SELECT COUNT(*) FROM sessions) AS sessions, '
        '(SELECT COUNT(*) FROM session_notes) AS notes, '
        '(SELECT COUNT(*) FROM app_usage_segments) AS segments, '
        '(SELECT COUNT(*) FROM daily_app_usages) AS daily, '
        '(SELECT MIN(started_at) FROM app_usage_segments) AS oldest_segment, '
        '(SELECT MIN(day) FROM daily_app_usages) AS oldest_day, '
        '(SELECT COUNT(*) FROM user_notes) AS user_notes, '
        '(SELECT COUNT(*) FROM user_notes WHERE kind = 2) AS password_notes, '
        '(SELECT page_count * page_size FROM pragma_page_count(), pragma_page_size()) AS bytes',
      ).getSingle().then((r) {
        DateTime? date(String c) {
          final v = r.read<int?>(c);
          return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v * 1000);
        }

        final a = date('oldest_segment');
        final b = date('oldest_day');
        return StorageStats(
          bytes: r.read<int>('bytes'),
          activeTasks: r.read<int>('active_tasks'),
          doneTasks: r.read<int>('done_tasks'),
          sessions: r.read<int>('sessions'),
          notes: r.read<int>('notes'),
          activityRecords: r.read<int>('segments'),
          dailyTotals: r.read<int>('daily'),
          oldestActivity: a == null ? b : (b == null || a.isBefore(b) ? a : b),
          userNotes: r.read<int>('user_notes'),
          passwordNotes: r.read<int>('password_notes'),
        );
      });

  // ------------------------------------------------------------ backup

  /// Writes a complete, consistent copy of the database to [path] and
  /// checks it can be read back. Throws if anything goes wrong.
  Future<void> backupTo(String path) async {
    final tmp = File('$path.tmp');
    if (await tmp.exists()) await tmp.delete();
    await db.customStatement('VACUUM INTO ?', [tmp.path]);
    await _verifyBackup(tmp.path);
    final target = File(path);
    if (await target.exists()) await target.delete();
    await tmp.rename(path);
  }

  Future<void> _verifyBackup(String path) async {
    await db.customStatement('ATTACH DATABASE ? AS bk', [path]);
    try {
      final check = await db.customSelect('PRAGMA bk.quick_check').getSingle();
      if (check.data.values.first != 'ok') {
        throw const FileSystemException('The backup file could not be verified.');
      }
      final counts = await db
          .customSelect('SELECT (SELECT COUNT(*) FROM main.tasks) AS a, '
              '(SELECT COUNT(*) FROM bk.tasks) AS b')
          .getSingle();
      if (counts.read<int>('a') != counts.read<int>('b')) {
        throw const FileSystemException('The backup file is incomplete.');
      }
    } finally {
      await db.customStatement('DETACH DATABASE bk');
    }
  }

  /// Replaces all current data with the backup at [path]. A copy of the
  /// current data is saved to [safetyCopyPath] first.
  Future<void> restoreFrom(String path, {required String safetyCopyPath}) async {
    await db.customStatement('ATTACH DATABASE ? AS bk', [path]);
    try {
      final tables = {
        for (final r in await db
            .customSelect("SELECT name FROM bk.sqlite_master WHERE type = 'table'")
            .get())
          r.read<String>('name'),
      };
      if (!tables.containsAll(const {'tasks', 'sessions'})) {
        throw const FormatException('This file is not a TaskTrail backup.');
      }
      final version =
          (await db.customSelect('PRAGMA bk.user_version').getSingle()).data.values.first as int;
      if (version > db.schemaVersion) {
        throw const FormatException(
            'This backup was made by a newer version of TaskTrail. Update the app first.');
      }
      final check = await db.customSelect('PRAGMA bk.quick_check').getSingle();
      if (check.data.values.first != 'ok') {
        throw const FormatException('The backup file is damaged.');
      }

      await db.customStatement('DETACH DATABASE bk');
      await backupTo(safetyCopyPath);
      await db.customStatement('ATTACH DATABASE ? AS bk', [path]);

      await db.transaction(() async {
        for (final t in _restoreTables.reversed) {
          await db.customStatement('DELETE FROM main.$t');
        }
        for (final t in _restoreTables) {
          if (!tables.contains(t)) continue;
          // Copy the columns both versions have, so older backups work.
          final mine = await _columns('main', t);
          final theirs = await _columns('bk', t);
          final cols = mine.where(theirs.contains).map((c) => '"$c"').join(', ');
          await db.customStatement('INSERT INTO main.$t ($cols) SELECT $cols FROM bk.$t');
        }
      });
    } finally {
      try {
        await db.customStatement('DETACH DATABASE bk');
      } catch (_) {
        // Already detached.
      }
    }
    db.markTablesUpdated(db.allTables);
  }

  Future<List<String>> _columns(String schema, String table) async => [
        for (final r in await db.customSelect('PRAGMA $schema.table_info($table)').get())
          r.read<String>('name'),
      ];

  // ---------------------------------------------------------------- CSV

  /// Writes the export into a new folder inside [parentDir]:
  /// - task_report.csv / .html: each task with its sessions and their notes
  /// - daily_activity.csv: time per app per day
  /// - app_activity_detail.csv: only with [includeWindowTitles]
  /// - tasks/sessions/notes.csv: only with [includeRawTables]
  /// - my_notes.csv / .html: Notes tab, only with [includeMyNotes]
  /// Password notes are never exported.
  Future<CsvExportResult> export(
    String parentDir, {
    bool completedOnly = false,
    bool includeWindowTitles = false,
    bool includeRawTables = false,
    bool includeMyNotes = true,
    DateTime? now,
  }) async {
    final generated = now ?? DateTime.now();
    final stamp = DateFormat('yyyy-MM-dd HHmm').format(generated);
    final dir = Directory(p.join(parentDir, 'TaskTrail export $stamp'));
    await dir.create(recursive: true);
    final files = <String>[];

    Future<void> write(String name, List<String> header, Iterable<List<Object?>> rows) async {
      final buf = StringBuffer('﻿'); // BOM so Excel reads UTF-8.
      buf.writeln(header.map(_csvField).join(','));
      for (final r in rows) {
        buf.writeln(r.map(_csvField).join(','));
      }
      await File(p.join(dir.path, name)).writeAsString(buf.toString());
      files.add(name);
    }

    final allTasks = await db.select(db.tasks).get();
    final tasks = completedOnly
        ? allTasks.where((t) => t.status == TaskStatus.done).toList()
        : allTasks;
    final taskById = {for (final t in tasks) t.id: t};
    final sessions = (await (db.select(db.sessions)
              ..orderBy([(s) => OrderingTerm.asc(s.startedAt)]))
            .get())
        .where((s) => taskById.containsKey(s.taskId))
        .toList();
    final sessionById = {for (final s in sessions) s.id: s};
    final totals = <int, Duration>{};
    for (final s in sessions) {
      if (s.endedAt == null) continue;
      totals[s.taskId] = (totals[s.taskId] ?? Duration.zero) + s.endedAt!.difference(s.startedAt);
    }
    final notes = (await (db.select(db.sessionNotes)
              ..orderBy([(n) => OrderingTerm.asc(n.createdAt)]))
            .get())
        .where((n) => sessionById.containsKey(n.sessionId))
        .toList();

    // Combined report: task -> sessions -> notes, oldest task first.
    final notesBySession = <int, List<SessionNote>>{};
    for (final n in notes) {
      notesBySession.putIfAbsent(n.sessionId, () => []).add(n);
    }
    final sessionsByTask = <int, List<SessionReport>>{};
    for (final s in sessions) {
      sessionsByTask
          .putIfAbsent(s.taskId, () => [])
          .add(SessionReport(s, notesBySession[s.id] ?? const []));
    }
    final allNotes = await (db.select(db.userNotes)
          ..orderBy([
            (n) => OrderingTerm.desc(n.pinned),
            (n) => OrderingTerm.desc(n.updatedAt),
          ]))
        .get();
    final shareable = allNotes.where((n) => n.kind != NoteKind.password).toList();
    final notesByTask = <int, List<UserNote>>{};
    for (final n in shareable) {
      if (n.taskId != null) notesByTask.putIfAbsent(n.taskId!, () => []).add(n);
    }
    final reports = [
      for (final t in [...tasks]..sort((a, b) => a.createdAt.compareTo(b.createdAt)))
        TaskReport(t, sessionsByTask[t.id] ?? const [], notesByTask[t.id] ?? const []),
    ];
    await write('task_report.csv', taskReportHeader, taskReportRows(reports));
    await File(p.join(dir.path, 'task_report.html'))
        .writeAsString(taskReportHtml(reports, generated: generated));
    files.add('task_report.html');

    if (includeMyNotes) {
      final everyTask = {for (final t in allTasks) t.id: t};
      await write('my_notes.csv', myNotesHeader, myNotesRows(shareable, everyTask));
      await File(p.join(dir.path, 'my_notes.html')).writeAsString(myNotesHtml(
        shareable,
        everyTask,
        generated: generated,
        hiddenPasswords: allNotes.length - shareable.length,
      ));
      files.add('my_notes.html');
    }
    if (includeRawTables) {
      await _writeRawTables(write, tasks, taskById, sessions, sessionById, notes, totals);
    }
    await _writeActivity(write, includeWindowTitles);
    return CsvExportResult(dir.path, files);
  }

  Future<void> _writeRawTables(
    Future<void> Function(String, List<String>, Iterable<List<Object?>>) write,
    List<Task> tasks,
    Map<int, Task> taskById,
    List<Session> sessions,
    Map<int, Session> sessionById,
    List<SessionNote> notes,
    Map<int, Duration> totals,
  ) async {
    await write(
      'tasks.csv',
      ['Task ID', 'Title', 'Description', 'Status', 'Created', 'Planned start', 'Planned end',
        'Completed', 'Time tracked', 'Seconds tracked'],
      [
        for (final t in tasks)
          [
            t.id, t.title, t.description, t.status == TaskStatus.done ? 'Done' : 'To do',
            formatStamp(t.createdAt),
            t.plannedAllDay && t.plannedStart != null
                ? '${DateFormat('yyyy-MM-dd').format(t.plannedStart!)} (all day)'
                : formatStamp(t.plannedStart),
            formatStamp(t.plannedEnd), formatStamp(t.completedAt),
            formatClock(totals[t.id] ?? Duration.zero), (totals[t.id] ?? Duration.zero).inSeconds,
          ],
      ],
    );

    await write(
      'sessions.csv',
      ['Session ID', 'Task ID', 'Task', 'Started', 'Ended', 'Duration', 'Seconds', 'Pause reason'],
      [
        for (final s in sessions)
          [
            s.id, s.taskId, taskById[s.taskId]?.title, formatStamp(s.startedAt), formatStamp(s.endedAt),
            s.endedAt == null ? 'running' : formatClock(s.endedAt!.difference(s.startedAt)),
            s.endedAt?.difference(s.startedAt).inSeconds, s.pauseReason,
          ],
      ],
    );

    await write(
      'notes.csv',
      ['Note ID', 'Session ID', 'Task', 'Time', 'Note'],
      [
        for (final n in notes)
          [n.id, n.sessionId, taskById[sessionById[n.sessionId]!.taskId]?.title, formatStamp(n.createdAt), n.body],
      ],
    );
  }

  Future<void> _writeActivity(
    Future<void> Function(String, List<String>, Iterable<List<Object?>>) write,
    bool includeWindowTitles,
  ) async {
    // Daily activity: detailed records split by day, plus summarised days.
    final segments = await (db.select(db.appUsageSegments)
          ..orderBy([(u) => OrderingTerm.asc(u.startedAt)]))
        .get();
    final daily = splitByDay(segments);
    for (final d in await db.select(db.dailyAppUsages).get()) {
      final key = (d.day, d.appName);
      daily[key] = (daily[key] ?? 0) + d.seconds;
    }
    final days = daily.entries.toList()
      ..sort((a, b) {
        final c = a.key.$1.compareTo(b.key.$1);
        return c != 0 ? c : b.value.compareTo(a.value);
      });
    await write(
      'daily_activity.csv',
      ['Date', 'App', 'Time', 'Minutes', 'Seconds'],
      [
        for (final e in days)
          [
            DateFormat('yyyy-MM-dd').format(e.key.$1), e.key.$2,
            formatClock(Duration(seconds: e.value)), (e.value / 60).toStringAsFixed(1), e.value,
          ],
      ],
    );

    if (includeWindowTitles) {
      await write(
        'app_activity_detail.csv',
        ['App', 'Window title', 'Started', 'Ended', 'Seconds'],
        [
          for (final s in segments)
            [s.appName, s.windowTitle, formatStamp(s.startedAt), formatStamp(s.endedAt),
              s.endedAt.difference(s.startedAt).inSeconds],
        ],
      );
    }
  }

  static String _csvField(Object? v) {
    var s = v?.toString() ?? '';
    // Stop spreadsheet apps treating text like "=cmd" as a formula.
    if (v is String && s.isNotEmpty && '=+-@\t\r'.contains(s[0])) s = "'$s";
    if (s.contains(RegExp('[",\n\r]'))) s = '"${s.replaceAll('"', '""')}"';
    return s;
  }

  // ----------------------------------------------------------- clean-up

  Future<CleanupCounts> previewCleanup(CleanupOptions o) async {
    final cutoff = _secs(o.before);
    final row = await db.customSelect(
      'SELECT '
      '(SELECT COUNT(*) FROM app_usage_segments WHERE ended_at <= ?1) AS segments, '
      '(SELECT COUNT(*) FROM daily_app_usages WHERE day < ?1) AS daily, '
      '(SELECT COUNT(*) FROM tasks WHERE status = 1 AND completed_at < ?1) AS tasks, '
      '(SELECT COUNT(*) FROM sessions WHERE task_id IN '
      '  (SELECT id FROM tasks WHERE status = 1 AND completed_at < ?1)) AS sessions',
      variables: [Variable.withInt(cutoff)],
    ).getSingle();
    final touchesActivity = o.summariseActivity || o.deleteActivity;
    return CleanupCounts(
      activityRecords: touchesActivity ? row.read<int>('segments') : 0,
      dailyTotals: o.deleteActivity ? row.read<int>('daily') : 0,
      tasks: o.deleteCompletedTasks ? row.read<int>('tasks') : 0,
      sessions: o.deleteCompletedTasks ? row.read<int>('sessions') : 0,
    );
  }

  /// Applies [o], then compacts the database file so the space is freed.
  Future<void> cleanup(CleanupOptions o) async {
    final cutoff = _secs(o.before);
    await db.transaction(() async {
      if (o.deleteActivity) {
        await db.customStatement('DELETE FROM app_usage_segments WHERE ended_at <= ?', [cutoff]);
        await db.customStatement('DELETE FROM daily_app_usages WHERE day < ?', [cutoff]);
      } else if (o.summariseActivity) {
        final old = await (db.select(db.appUsageSegments)
              ..where((u) => u.endedAt.isSmallerOrEqualValue(o.before)))
            .get();
        for (final e in splitByDay(old).entries) {
          await db.customStatement(
            'INSERT INTO daily_app_usages (day, app_name, seconds) VALUES (?, ?, ?) '
            'ON CONFLICT (day, app_name) DO UPDATE SET seconds = seconds + excluded.seconds',
            [_secs(e.key.$1), e.key.$2, e.value],
          );
        }
        await db.customStatement('DELETE FROM app_usage_segments WHERE ended_at <= ?', [cutoff]);
      }
      if (o.deleteCompletedTasks) {
        // Sessions and notes go with their task (ON DELETE CASCADE).
        await db.customStatement(
            'DELETE FROM tasks WHERE status = 1 AND completed_at < ?', [cutoff]);
      }
    });
    db.markTablesUpdated(db.allTables);
    await db.customStatement('VACUUM');
  }
}

/// Seconds per (local day, app), splitting records that cross midnight.
Map<(DateTime, String), int> splitByDay(Iterable<AppUsageSegment> segments) {
  final out = <(DateTime, String), int>{};
  for (final s in segments) {
    var start = s.startedAt;
    while (start.isBefore(s.endedAt)) {
      final day = startOfDay(start);
      final next = DateTime(day.year, day.month, day.day + 1);
      final end = s.endedAt.isBefore(next) ? s.endedAt : next;
      final secs = end.difference(start).inSeconds;
      if (secs > 0) out[(day, s.appName)] = (out[(day, s.appName)] ?? 0) + secs;
      start = end;
    }
  }
  return out;
}
