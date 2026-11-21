import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tasktrail/data/database.dart';
import 'package:tasktrail/data/providers.dart';
import 'package:tasktrail/features/calendar/calendar_page.dart';
import 'package:tasktrail/features/tray/tray_controller.dart';

AppDatabase memoryDb() =>
    AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));

void main() {
  testWidgets('planned tasks show on the calendar, and can be hidden', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = memoryDb();
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day, 10);
    await tester.runAsync(() async {
      await db.addTask('Write report',
          schedule: TaskSchedule(start: start, end: start.add(const Duration(hours: 1))));
      await db.addTask('Unscheduled');
    });

    final container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: CalendarPage())),
    ));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }

    expect(find.text('Write report'), findsWidgets);
    expect(find.textContaining('Planned 10:00'), findsWidgets);
    expect(find.text('Unscheduled'), findsNothing);

    await tester.tap(find.text('Planned'));
    await tester.pump();
    expect(find.text('Write report'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.runAsync(db.close);
  });

  test('the close-button choice is remembered', () async {
    final db = memoryDb();
    addTearDown(db.close);
    final first = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    expect(await first.read(closeActionProvider.future), CloseAction.ask);
    await first.read(closeActionProvider.notifier).set(CloseAction.tray);
    first.dispose();

    final second = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    addTearDown(second.dispose);
    expect(await second.read(closeActionProvider.future), CloseAction.tray);
  });
}
