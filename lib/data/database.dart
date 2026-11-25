import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

enum TaskStatus { active, done }

/// Kinds of notes in the Notes tab.
enum NoteKind { text, link, password }

/// A to-do item the user can time.
class Tasks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text().withLength(min: 1, max: 200)();
  TextColumn get description => text().withDefault(const Constant(''))();
  IntColumn get status =>
      intEnum<TaskStatus>().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  /// When the user finished. Set by the user, so it can be earlier than
  /// the moment they ticked the task off.
  DateTimeColumn get completedAt => dateTime().nullable()();

  /// When the user plans to start and (optionally) finish.
  DateTimeColumn get plannedStart => dateTime().nullable()();
  DateTimeColumn get plannedEnd => dateTime().nullable()();

  /// First reminder this many minutes before [plannedStart]; null = off.
  IntColumn get remindBefore => integer().nullable()();

  /// Repeat the reminder every N minutes until the start; null = once.
  IntColumn get remindEvery => integer().nullable()();

  /// Planned for a day, with no start time. [plannedStart] is then local
  /// midnight of that day and [plannedEnd] is null.
  BoolColumn get plannedAllDay => boolean().withDefault(const Constant(false))();

  /// All-day tasks: remind at this time of day (minutes after local
  /// midnight, e.g. 360 = 6:00 AM) on the planned day; null = no reminder.
  /// Timed tasks use [remindBefore] instead.
  IntColumn get remindAtMinute => integer().nullable()();
}

/// Total time per app per day. Clean-up replaces old [AppUsageSegments]
/// with these so history stays visible while the database shrinks.
class DailyAppUsages extends Table {
  /// Local midnight of the day.
  DateTimeColumn get day => dateTime()();
  TextColumn get appName => text()();
  IntColumn get seconds => integer()();

  @override
  Set<Column> get primaryKey => {day, appName};
}

/// A note the user writes in the Notes tab, optionally linked to a task.
/// Password notes are hidden behind the device lock in the app and never
/// included in exports. They are stored unencrypted in this local database.
@TableIndex(name: 'user_notes_task_idx', columns: {#taskId})
class UserNotes extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get kind => intEnum<NoteKind>().withDefault(const Constant(0))();
  TextColumn get title => text().withDefault(const Constant(''))();

  /// Text notes: the content. Link/password notes: extra notes.
  TextColumn get body => text().withDefault(const Constant(''))();

  /// Link notes: the address. Password notes: the website (optional).
  TextColumn get url => text().withDefault(const Constant(''))();

  /// Password notes only.
  TextColumn get username => text().withDefault(const Constant(''))();
  TextColumn get secret => text().withDefault(const Constant(''))();

  IntColumn get taskId =>
      integer().nullable().references(Tasks, #id, onDelete: KeyAction.setNull)();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Small key/value store for app preferences.
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// When a task is planned and how to remind about it.
class TaskSchedule {
  const TaskSchedule({
    this.start,
    this.end,
    this.remindBefore,
    this.remindEvery,
    this.allDay = false,
    this.remindAtMinute,
  });

  final DateTime? start;
  final DateTime? end;
  final int? remindBefore;
  final int? remindEvery;

  /// Date only, no start time (see [Tasks.plannedAllDay]).
  final bool allDay;

  /// All-day only: reminder time of day, in minutes after midnight.
  final int? remindAtMinute;
}

/// One stopwatch run for a task. `endedAt == null` means it is still running,
/// so the timer survives app restarts.
@TableIndex(name: 'sessions_task_idx', columns: {#taskId})
@TableIndex(name: 'sessions_ended_idx', columns: {#endedAt})
@TableIndex(name: 'sessions_started_idx', columns: {#startedAt})
class Sessions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get taskId =>
      integer().references(Tasks, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get endedAt => dateTime().nullable()();

  /// Optional reason the user gave when pausing this session.
  TextColumn get pauseReason => text().nullable()();
}

/// A timestamped note written while a session was running.
@TableIndex(name: 'session_notes_session_idx', columns: {#sessionId})
class SessionNotes extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get sessionId =>
      integer().references(Sessions, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get body => text()();
}

/// A continuous stretch of time one app/window was in the foreground.
/// Linked to sessions by time overlap, not by id, so it also covers
/// time when no timer was running.
@TableIndex(name: 'usage_time_idx', columns: {#startedAt, #endedAt})
class AppUsageSegments extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get appName => text()();
  TextColumn get windowTitle => text().withDefault(const Constant(''))();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get endedAt => dateTime()();
}

@DriftDatabase(
    tables: [Tasks, Sessions, SessionNotes, AppUsageSegments, Settings, DailyAppUsages, UserNotes])
class AppDatabase extends _$AppDatabase {
  /// Stored only on this device, in the app's private support directory.
  AppDatabase([QueryExecutor? executor])
      : super(executor ?? driftDatabase(name: 'tasktrail'));

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        // Indexes are declared with @TableIndex, so createAll makes them.
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 2) await m.addColumn(sessions, sessions.pauseReason);
          if (from < 3) {
            await m.addColumn(tasks, tasks.plannedStart);
            await m.addColumn(tasks, tasks.plannedEnd);
            await m.addColumn(tasks, tasks.remindBefore);
            await m.addColumn(tasks, tasks.remindEvery);
            await m.createTable(settings);
          }
          if (from < 4) await m.createTable(dailyAppUsages);
          if (from < 5) await m.createTable(userNotes);
          if (from < 7) {
            await m.addColumn(tasks, tasks.plannedAllDay);
            await m.addColumn(tasks, tasks.remindAtMinute);
          }
          if (from < 6) {
            // IF NOT EXISTS: early installs already have usage_time_idx
            // (it used to be created only for brand-new databases).
            for (final sql in const [
              'CREATE INDEX IF NOT EXISTS sessions_task_idx ON sessions (task_id)',
              'CREATE INDEX IF NOT EXISTS sessions_ended_idx ON sessions (ended_at)',
              'CREATE INDEX IF NOT EXISTS sessions_started_idx ON sessions (started_at)',
              'CREATE INDEX IF NOT EXISTS session_notes_session_idx ON session_notes (session_id)',
              'CREATE INDEX IF NOT EXISTS usage_time_idx ON app_usage_segments (started_at, ended_at)',
              'CREATE INDEX IF NOT EXISTS user_notes_task_idx ON user_notes (task_id)',
            ]) {
              await customStatement(sql);
            }
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  // ---------------------------------------------------------------- tasks

  Stream<List<Task>> watchTasks() => (select(tasks)
        ..orderBy([
          (t) => OrderingTerm.asc(t.status),
          (t) => OrderingTerm.desc(t.createdAt),
        ]))
      .watch();

  Stream<Task?> watchTask(int id) =>
      (select(tasks)..where((t) => t.id.equals(id))).watchSingleOrNull();

  Future<int> addTask(String title,
          {String description = '', TaskSchedule schedule = const TaskSchedule()}) =>
      into(tasks).insert(TasksCompanion.insert(
        title: title.trim(),
        description: Value(description.trim()),
        plannedStart: Value(schedule.start),
        plannedEnd: Value(schedule.end),
        remindBefore: Value(schedule.remindBefore),
        remindEvery: Value(schedule.remindEvery),
        plannedAllDay: Value(schedule.allDay),
        remindAtMinute: Value(schedule.remindAtMinute),
      ));

  Future<void> setSchedule(int id, TaskSchedule schedule) =>
      (update(tasks)..where((t) => t.id.equals(id))).write(TasksCompanion(
        plannedStart: Value(schedule.start),
        plannedEnd: Value(schedule.end),
        remindBefore: Value(schedule.remindBefore),
        remindEvery: Value(schedule.remindEvery),
        plannedAllDay: Value(schedule.allDay),
        remindAtMinute: Value(schedule.remindAtMinute),
      ));

  /// Active tasks that have a planned start and a reminder.
  Future<List<Task>> tasksWithReminders() => (select(tasks)
        ..where((t) =>
            t.status.equalsValue(TaskStatus.active) &
            t.plannedStart.isNotNull() &
            (t.remindBefore.isNotNull() | t.remindAtMinute.isNotNull())))
      .get();

  Future<void> updateTask(int id, {String? title, String? description}) =>
      (update(tasks)..where((t) => t.id.equals(id))).write(TasksCompanion(
        title: title == null ? const Value.absent() : Value(title.trim()),
        description: description == null
            ? const Value.absent()
            : Value(description.trim()),
      ));

  /// Marks a task done at [at] (default now; never in the future), or
  /// back to active. Finishing also stops its running session, at the
  /// finish time if that is after the session started.
  Future<void> setTaskDone(int id, bool done, {DateTime? at}) =>
      transaction(() async {
        final now = DateTime.now();
        final finished = at == null || at.isAfter(now) ? now : at;
        if (done) {
          final running = await (select(sessions)
                ..where((s) => s.taskId.equals(id) & s.endedAt.isNull()))
              .get();
          for (final s in running) {
            final end = finished.isBefore(s.startedAt) ? s.startedAt : finished;
            await (update(sessions)..where((x) => x.id.equals(s.id)))
                .write(SessionsCompanion(endedAt: Value(end)));
          }
        }
        await (update(tasks)..where((t) => t.id.equals(id))).write(
          TasksCompanion(
            status: Value(done ? TaskStatus.done : TaskStatus.active),
            completedAt: Value(done ? finished : null),
          ),
        );
      });

  Future<void> deleteTask(int id) =>
      (delete(tasks)..where((t) => t.id.equals(id))).go();

  /// Total finished-session time per task id.
  Stream<Map<int, Duration>> watchTaskTotals() => customSelect(
        'SELECT task_id, SUM(ended_at - started_at) AS total '
        'FROM sessions WHERE ended_at IS NOT NULL GROUP BY task_id',
        readsFrom: {sessions},
      ).watch().map((rows) => {
            for (final r in rows)
              r.read<int>('task_id'):
                  Duration(seconds: r.read<int?>('total') ?? 0),
          });

  // ------------------------------------------------------------- sessions

  Stream<Session?> watchRunningSession() => (select(sessions)
        ..where((s) => s.endedAt.isNull())
        ..orderBy([(s) => OrderingTerm.desc(s.startedAt)])
        ..limit(1))
      .watchSingleOrNull();

  Future<Session?> runningSession() => (select(sessions)
        ..where((s) => s.endedAt.isNull())
        ..limit(1))
      .getSingleOrNull();

  Stream<Session?> watchSession(int id) =>
      (select(sessions)..where((s) => s.id.equals(id))).watchSingleOrNull();

  Stream<List<Session>> watchSessionsForTask(int taskId) => (select(sessions)
        ..where((s) => s.taskId.equals(taskId))
        ..orderBy([(s) => OrderingTerm.desc(s.startedAt)]))
      .watch();

  /// Starts a timer for [taskId]. Only one timer runs at a time, so any
  /// other running session is stopped first.
  Future<int> startSession(int taskId, {DateTime? at}) =>
      transaction(() async {
        final now = at ?? DateTime.now();
        await (update(sessions)..where((s) => s.endedAt.isNull()))
            .write(SessionsCompanion(endedAt: Value(now)));
        return into(sessions).insert(
            SessionsCompanion.insert(taskId: taskId, startedAt: now));
      });

  Future<void> stopSession(int id, {DateTime? at}) =>
      (update(sessions)..where((s) => s.id.equals(id) & s.endedAt.isNull()))
          .write(SessionsCompanion(endedAt: Value(at ?? DateTime.now())));

  /// Saves the reason given when pausing; blank clears it.
  Future<void> setPauseReason(int id, String? reason) {
    final r = reason?.trim() ?? '';
    return (update(sessions)..where((s) => s.id.equals(id)))
        .write(SessionsCompanion(pauseReason: Value(r.isEmpty ? null : r)));
  }

  /// Sessions overlapping [from, to), including a running one.
  Stream<List<Session>> watchSessionsBetween(DateTime from, DateTime to) =>
      (select(sessions)
            ..where((s) =>
                s.startedAt.isSmallerThanValue(to) &
                (s.endedAt.isNull() | s.endedAt.isBiggerThanValue(from)))
            ..orderBy([(s) => OrderingTerm.asc(s.startedAt)]))
          .watch();

  Future<void> deleteSession(int id) =>
      (delete(sessions)..where((s) => s.id.equals(id))).go();

  // ---------------------------------------------------------------- notes

  Stream<List<SessionNote>> watchNotes(int sessionId) => (select(sessionNotes)
        ..where((n) => n.sessionId.equals(sessionId))
        ..orderBy([(n) => OrderingTerm.asc(n.createdAt)]))
      .watch();

  Future<int> addNote(int sessionId, String body, {DateTime? at}) =>
      into(sessionNotes).insert(SessionNotesCompanion.insert(
          sessionId: sessionId,
          body: body.trim(),
          createdAt: at ?? DateTime.now()));

  Future<void> deleteNote(int id) =>
      (delete(sessionNotes)..where((n) => n.id.equals(id))).go();

  // ----------------------------------------------------------- user notes

  /// Pinned first, then most recently edited.
  Stream<List<UserNote>> watchUserNotes() => (select(userNotes)
        ..orderBy([
          (n) => OrderingTerm.desc(n.pinned),
          (n) => OrderingTerm.desc(n.updatedAt),
        ]))
      .watch();

  Stream<UserNote?> watchUserNote(int id) =>
      (select(userNotes)..where((n) => n.id.equals(id))).watchSingleOrNull();

  Stream<List<UserNote>> watchUserNotesForTask(int taskId) => (select(userNotes)
        ..where((n) => n.taskId.equals(taskId))
        ..orderBy([(n) => OrderingTerm.desc(n.updatedAt)]))
      .watch();

  Future<int> createUserNote(NoteKind kind, {int? taskId, String title = ''}) {
    final now = DateTime.now();
    return into(userNotes).insert(UserNotesCompanion.insert(
      kind: Value(kind),
      title: Value(title),
      taskId: Value(taskId),
      createdAt: Value(now),
      updatedAt: Value(now),
    ));
  }

  /// Saves edited fields and bumps the edit time.
  Future<void> updateUserNote(int id, UserNotesCompanion fields) =>
      (update(userNotes)..where((n) => n.id.equals(id)))
          .write(fields.copyWith(updatedAt: Value(DateTime.now())));

  /// Pinning doesn't count as an edit, so it keeps its place by edit time.
  Future<void> setUserNotePinned(int id, bool pinned) =>
      (update(userNotes)..where((n) => n.id.equals(id)))
          .write(UserNotesCompanion(pinned: Value(pinned)));

  Future<void> deleteUserNote(int id) =>
      (delete(userNotes)..where((n) => n.id.equals(id))).go();

  // ------------------------------------------------------------- settings

  Future<String?> getSetting(String key) async =>
      (await (select(settings)..where((s) => s.key.equals(key))).getSingleOrNull())
          ?.value;

  Future<void> setSetting(String key, String value) => into(settings)
      .insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));

  // ------------------------------------------------------------ app usage

  Future<int> startUsageSegment(
          String appName, String windowTitle, DateTime at) =>
      into(appUsageSegments).insert(AppUsageSegmentsCompanion.insert(
        appName: appName,
        windowTitle: Value(windowTitle),
        startedAt: at,
        endedAt: at,
      ));

  Future<void> setUsageSegmentEnd(int id, DateTime end) =>
      (update(appUsageSegments)..where((u) => u.id.equals(id)))
          .write(AppUsageSegmentsCompanion(endedAt: Value(end)));

  /// Segments that overlap the range [from, to).
  Stream<List<AppUsageSegment>> watchUsageBetween(DateTime from, DateTime to) =>
      (select(appUsageSegments)
            ..where((u) =>
                u.startedAt.isSmallerThanValue(to) &
                u.endedAt.isBiggerThanValue(from))
            ..orderBy([(u) => OrderingTerm.asc(u.startedAt)]))
          .watch();

  /// Summarised daily totals for days in [from, to).
  Stream<List<DailyAppUsage>> watchDailyUsageBetween(DateTime from, DateTime to) =>
      (select(dailyAppUsages)
            ..where((d) =>
                d.day.isBiggerOrEqualValue(from) & d.day.isSmallerThanValue(to)))
          .watch();
}
