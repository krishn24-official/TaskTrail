import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasktrail/data/database.dart';
import 'package:tasktrail/features/activity/activity_probe.dart';
import 'package:tasktrail/features/activity/activity_recorder.dart';
import 'package:tasktrail/features/activity/usage_summary.dart';

class FakeProbe implements ActivityProbe {
  ForegroundApp? app;
  Duration idle = Duration.zero;

  @override
  ForegroundApp? current() => app;

  @override
  Duration idleTime() => idle;
}

void main() {
  late AppDatabase db;
  late FakeProbe probe;
  late DateTime now;
  late ActivityRecorder recorder;

  setUp(() {
    db = AppDatabase(DatabaseConnection(NativeDatabase.memory(),
        closeStreamsSynchronously: true));
    probe = FakeProbe();
    now = DateTime(2026, 1, 1, 9);
    // These tests tick minutes apart to stand in for continuous sampling,
    // so the sleep detection is set out of the way here.
    recorder = ActivityRecorder(
        db: db, probe: probe, clock: () => now, maxTickGap: const Duration(days: 1));
  });

  tearDown(() => db.close());

  Future<void> at(int minutes, {ForegroundApp? app, Duration? idle}) async {
    now = DateTime(2026, 1, 1, 9).add(Duration(minutes: minutes));
    probe.app = app;
    probe.idle = idle ?? Duration.zero;
    await recorder.tick();
  }

  const code = ForegroundApp(appName: 'Code.exe', windowTitle: 'main.dart');
  const chrome = ForegroundApp(appName: 'chrome.exe', windowTitle: 'Docs');

  group('sleep', () {
    late ActivityRecorder real;
    Future<void> atSec(int seconds, {ForegroundApp? app}) async {
      now = DateTime(2026, 1, 1, 9).add(Duration(seconds: seconds));
      probe.app = app;
      probe.idle = Duration.zero;
      await real.tick();
    }

    Future<Map<String, int>> minutesByApp() async {
      final usage = summarizeUsage(
          await db.watchUsageBetween(DateTime(2026), DateTime(2027)).first,
          DateTime(2026),
          DateTime(2027));
      return {for (final u in usage) u.appName: u.total.inMinutes};
    }

    setUp(() => real = ActivityRecorder(db: db, probe: probe, clock: () => now));

    test('time while the computer slept is not counted', () async {
      // Ticks every 2 s for 10 min, then the lid closes for 8 hours.
      for (var s = 0; s <= 600; s += 2) {
        await atSec(s, app: code);
      }
      // Wakes up in the same app: the old record must not stretch over the night.
      // Then 5 more minutes of normal 2-second ticks.
      for (var s = 600 + 8 * 3600; s <= 600 + 8 * 3600 + 300; s += 2) {
        await atSec(s, app: code);
      }
      await real.stop();
      expect(await minutesByApp(), {'Code.exe': 15});
    });

    test('quitting right after waking does not count the sleep', () async {
      await atSec(0, app: code);
      await atSec(60, app: code);
      now = DateTime(2026, 1, 1, 17);
      await real.stop();
      expect(await minutesByApp(), {'Code.exe': 1});
    });
  });

  test('records app switches as segments', () async {
    await at(0, app: code);
    await at(10, app: code);
    await at(10, app: chrome);
    await at(15, app: chrome);
    await recorder.stop();

    final usage = summarizeUsage(
        await db.watchUsageBetween(DateTime(2026), DateTime(2027)).first,
        DateTime(2026),
        DateTime(2027));
    expect({for (final u in usage) u.appName: u.total.inMinutes},
        {'Code.exe': 10, 'chrome.exe': 5});
  });

  test('ends segment at last input when the user goes idle', () async {
    await at(0, app: code);
    await at(10, app: code, idle: const Duration(minutes: 3));
    final segs = await db.watchUsageBetween(DateTime(2026), DateTime(2027)).first;
    expect(segs.single.endedAt, DateTime(2026, 1, 1, 9, 7));
  });

  test('summary clips segments to the session range', () async {
    await at(0, app: code);
    await at(60, app: chrome);
    final usage = summarizeUsage(
        await db.watchUsageBetween(DateTime(2026), DateTime(2027)).first,
        DateTime(2026, 1, 1, 9, 30),
        DateTime(2026, 1, 1, 9, 45));
    expect(usage.single.total, const Duration(minutes: 15));
  });

  test('starting a timer stops the one already running', () async {
    final a = await db.addTask('A');
    final b = await db.addTask('B');
    final s1 = await db.startSession(a, at: DateTime(2026, 1, 1, 9));
    await db.startSession(b, at: DateTime(2026, 1, 1, 9, 20));
    final running = await db.watchRunningSession().first;
    expect(running!.taskId, b);
    final totals = await db.watchTaskTotals().first;
    expect(totals[a], const Duration(minutes: 20));
    expect((await db.watchSession(s1).first)!.endedAt, isNotNull);
  });

  test('pause reason is saved and blank clears it', () async {
    final a = await db.addTask('A');
    final s = await db.startSession(a, at: DateTime(2026, 1, 1, 9));
    await db.stopSession(s, at: DateTime(2026, 1, 1, 10));
    await db.setPauseReason(s, '  Lunch ');
    expect((await db.watchSession(s).first)!.pauseReason, 'Lunch');
    await db.setPauseReason(s, '   ');
    expect((await db.watchSession(s).first)!.pauseReason, isNull);
  });

  test('sessionsBetween includes overlapping and running sessions', () async {
    final a = await db.addTask('A');
    final early = await db.startSession(a, at: DateTime(2026, 1, 1, 8));
    await db.stopSession(early, at: DateTime(2026, 1, 1, 9));
    final late = await db.startSession(a, at: DateTime(2026, 1, 1, 23));
    await db.stopSession(late, at: DateTime(2026, 1, 2, 1));
    final running = await db.startSession(a, at: DateTime(2026, 1, 2, 9));

    final day2 = await db
        .watchSessionsBetween(DateTime(2026, 1, 2), DateTime(2026, 1, 3))
        .first;
    expect(day2.map((s) => s.id), [late, running]);
  });

  test('unread counters and unsaved markers are ignored in window titles', () {
    expect(normalizeWindowTitle('(3) Inbox - Gmail'), 'Inbox - Gmail');
    expect(normalizeWindowTitle('(99+) Inbox'), 'Inbox');
    expect(normalizeWindowTitle('[12] Slack'), 'Slack');
    expect(normalizeWindowTitle('● main.dart - tasktrail'), 'main.dart - tasktrail');
    expect(normalizeWindowTitle('*Untitled - Notepad'), 'Untitled - Notepad');
    expect(normalizeWindowTitle('(2) ● file.txt'), 'file.txt');
    expect(normalizeWindowTitle('Report (final).docx'), 'Report (final).docx');
    expect(normalizeWindowTitle('2024 plan'), '2024 plan');
  });

  test('a changing unread counter does not start a new record', () async {
    await at(0, app: const ForegroundApp(appName: 'chrome.exe', windowTitle: '(3) Inbox'));
    await at(5, app: const ForegroundApp(appName: 'chrome.exe', windowTitle: '(4) Inbox'));
    await at(9, app: const ForegroundApp(appName: 'chrome.exe', windowTitle: '(5) Inbox'));
    await recorder.stop();
    final segs = await db.watchUsageBetween(DateTime(2026), DateTime(2027)).first;
    expect(segs.single.windowTitle, 'Inbox');
    expect(segs.single.endedAt.difference(segs.single.startedAt), const Duration(minutes: 9));
  });

  test('prettyAppName', () {
    expect(prettyAppName('chrome.exe'), 'Chrome');
    expect(prettyAppName('Code.exe'), 'Code');
  });
}
