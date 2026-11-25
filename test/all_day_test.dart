import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tasktrail/data/database.dart';
import 'package:tasktrail/data/providers.dart';
import 'package:tasktrail/features/calendar/calendar_page.dart';
import 'package:tasktrail/features/reminders/reminders.dart';
import 'package:tasktrail/features/tasks/task_form.dart';

AppDatabase memoryDb() =>
    AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));

Future<void> settleDb(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
  }
}

void main() {
  group('all-day reminders', () {
    late AppDatabase db;
    setUp(() => db = memoryDb());
    tearDown(() => db.close());

    test('fire at the chosen local time of day on the planned date', () async {
      final day = DateTime(2026, 12, 1);
      final id = await db.addTask('Pay bills',
          schedule: TaskSchedule(start: day, allDay: true, remindAtMinute: 6 * 60));
      await db.addTask('No reminder', schedule: TaskSchedule(start: day, allDay: true));

      final tasks = await db.tasksWithReminders();
      expect(tasks.map((t) => t.title), ['Pay bills']);

      final due = dueReminders(tasks, DateTime(2026, 11, 30), DateTime(2026, 12, 2));
      expect(due, hasLength(1));
      final r = due.single;
      expect(r.task.id, id);
      expect(r.at, DateTime(2026, 12, 1, 6, 0)); // local time, so it follows the time zone
      expect(r.title, 'Today: Pay bills');
      // Doesn't collide with a timed reminder's id for the same task.
      expect(r.notificationId, isNot(DueReminder(r.task, 0).notificationId));

      // Outside the window: not due.
      expect(dueReminders(tasks, DateTime(2026, 12, 1, 6, 0), DateTime(2026, 12, 2)), isEmpty);
    });

    test('labels', () async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final id = await db.addTask('A',
          schedule: TaskSchedule(start: today, allDay: true, remindAtMinute: 6 * 60 + 30));
      final t = (await db.watchTask(id).first)!;
      expect(plannedLabel(t), 'Planned Today (all day)');
      expect(describeTaskReminder(t), startsWith('At 6:30'));
      expect(hasReminder(t), isTrue);
    });
  });

  testWidgets('skipping the time makes an all-day task reminded at 6:00 AM', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = memoryDb();
    final container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showNewTaskDialog(context, title: 'Dentist'),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await settleDb(tester);
    await tester.pumpAndSettle();

    // Change the start: keep the suggested date, then skip the time.
    await tester.tap(find.byTooltip('Change').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip time'));
    await tester.pumpAndSettle();

    expect(find.textContaining('All day'), findsOneWidget);
    expect(find.text('Planned day'), findsOneWidget);
    expect(find.textContaining('At 6:00'), findsOneWidget);
    expect(find.text('Expected end (optional)'), findsNothing);

    await tester.tap(find.text('Add task'));
    await settleDb(tester);
    await tester.pumpAndSettle();

    final task = (await tester.runAsync(() => db.select(db.tasks).getSingle()))!;
    expect(task.plannedAllDay, isTrue);
    expect(task.remindAtMinute, 6 * 60);
    expect(task.plannedEnd, isNull);
    expect(task.remindBefore, isNull);
    final s = task.plannedStart!;
    expect([s.hour, s.minute], [0, 0]);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.runAsync(db.close);
  });

  testWidgets('all-day tasks appear in the calendar\'s "All day" row', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = memoryDb();
    final now = DateTime.now();
    await tester.runAsync(() => db.addTask('Holiday prep',
        schedule: TaskSchedule(start: DateTime(now.year, now.month, now.day), allDay: true)));
    final container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: CalendarPage())),
    ));
    await settleDb(tester);

    expect(find.text('All day'), findsOneWidget);
    expect(find.text('Holiday prep'), findsOneWidget);
    expect(find.textContaining('Planned 12:00'), findsNothing); // not drawn at midnight

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.runAsync(db.close);
  });
}
