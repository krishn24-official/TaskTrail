// Renders screens at a real phone size (Galaxy A16: 1080x2340 px at 2.75x,
// about 393x851 logical). Any "overflowed" layout error fails the test.
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tasktrail/data/database.dart';
import 'package:tasktrail/data/providers.dart';
import 'package:tasktrail/features/calendar/calendar_page.dart';
import 'package:tasktrail/features/sessions/pause_dialog.dart';
import 'package:tasktrail/features/tasks/task_form.dart';

AppDatabase memoryDb() =>
    AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));

void usePhoneScreen(WidgetTester tester, {bool keyboardOpen = false}) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.75;
  if (keyboardOpen) {
    tester.view.viewInsets = const FakeViewPadding(bottom: 1000); // ~364 logical
  }
  addTearDown(tester.view.reset);
}

Future<void> settleDb(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
  }
}

void main() {
  testWidgets('pause dialog fits a phone with the keyboard open', (tester) async {
    usePhoneScreen(tester, keyboardOpen: true);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog<String>(
                context: context, builder: (_) => const PauseReasonDialog()),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Timer paused'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new task form fits a phone', (tester) async {
    usePhoneScreen(tester);
    final db = memoryDb();
    final container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showNewTaskDialog(context, title: 'Task 1'),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await settleDb(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Remind me'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.runAsync(db.close);
  });

  for (final view in ['Week', 'Month']) {
    testWidgets('calendar $view view fits a phone', (tester) async {
      usePhoneScreen(tester);
      final db = memoryDb();
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day, 10, 45);
      await tester.runAsync(() async {
        // A tracked session and a planned task at the same time, like the
        // screenshot that showed the overflow.
        final id = await db.addTask('Task 1 with a fairly long name',
            schedule: TaskSchedule(start: start));
        final s = await db.startSession(id, at: start);
        await db.stopSession(s, at: start.add(const Duration(minutes: 46)));
      });
      final container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: CalendarPage())),
      ));
      await settleDb(tester);
      await tester.tap(find.text(view));
      await settleDb(tester);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await tester.runAsync(db.close);
    });
  }
}
