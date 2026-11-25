import 'package:drift/drift.dart' show DatabaseConnection, Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tasktrail/data/database.dart';
import 'package:tasktrail/data/providers.dart';
import 'package:tasktrail/features/notes/notes_page.dart';
import 'package:tasktrail/features/tasks/task_detail.dart';
import 'package:tasktrail/features/tasks/tasks_page.dart';

AppDatabase memoryDb() =>
    AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));

void main() {
  test('selecting the already-selected task notifies again', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final seen = <int?>[];
    container.listen(selectedTaskProvider, (_, id) => seen.add(id));
    container.read(selectedTaskProvider.notifier).select(5);
    container.read(selectedTaskProvider.notifier).select(5); // e.g. a reminder for the open task
    expect(seen, [5, 5]);
  });

  group('pages', () {
    late AppDatabase db;
    late ProviderContainer container;

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      // A fixed amount of time, not pumpAndSettle: a focused text field's
      // blinking cursor never settles. 600 ms covers a route transition.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// Seeds the database with [seed] first: once the page is built, its
    /// queries run in the test's fake-async zone, and real-time database
    /// calls made from the test would wait behind them forever.
    Future<void> show(WidgetTester tester, Widget page, Size size,
        {Future<void> Function()? seed}) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      db = memoryDb();
      if (seed != null) await tester.runAsync(seed);
      container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: Scaffold(body: page)),
      ));
    }

    Future<void> tearDownPage(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
      container.dispose();
      await tester.runAsync(db.close);
    }

    testWidgets('on a phone, a task opened from elsewhere opens once, on top', (tester) async {
      late int id;
      await show(tester, const TasksPage(), const Size(400, 800),
          seed: () async => id = await db.addTask('Write report'));
      await settle(tester);
      expect(find.byType(TaskDetail), findsNothing);

      // As a reminder click does: only the selection changes.
      container.read(selectedTaskProvider.notifier).select(id);
      await settle(tester);
      expect(find.byType(TaskDetail), findsOneWidget);

      // Opening it again doesn't stack a second copy.
      container.read(selectedTaskProvider.notifier).select(id);
      await settle(tester);
      expect(find.byType(TaskDetail, skipOffstage: false), findsOneWidget);

      await tearDownPage(tester);
    });

    testWidgets('an open dialog is not closed or covered by a selection', (tester) async {
      late int id;
      await show(tester, const TasksPage(), const Size(400, 800),
          seed: () async => id = await db.addTask('Write report'));
      await settle(tester);

      showDialog<void>(
        context: tester.element(find.byType(TasksPage)),
        builder: (_) => const AlertDialog(content: Text('Typing something')),
      );
      await settle(tester);
      container.read(selectedTaskProvider.notifier).select(id);
      await settle(tester);

      expect(find.text('Typing something'), findsOneWidget);
      expect(find.byType(TaskDetail), findsNothing);

      Navigator.of(tester.element(find.text('Typing something'))).pop();
      await tearDownPage(tester);
    });

    testWidgets('opening another note while editing keeps the edit', (tester) async {
      late int a, b;
      await show(tester, const NotesPage(), const Size(1200, 900), seed: () async {
        a = await db.createUserNote(NoteKind.text, title: 'First');
        await db.updateUserNote(a, const UserNotesCompanion(body: Value('x')));
        b = await db.createUserNote(NoteKind.text, title: 'Second');
        await db.updateUserNote(b, const UserNotesCompanion(body: Value('y')));
      });
      container.read(selectedNoteProvider.notifier).select(a);
      await settle(tester);

      await tester.tap(find.text('Edit'));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Title'), 'First, edited');
      container.read(selectedNoteProvider.notifier).select(b); // not saved yet
      await settle(tester);

      // Read back through the page's own provider: the save ran in the
      // fake-async zone too.
      container.read(selectedNoteProvider.notifier).select(a);
      await settle(tester);
      expect(container.read(userNoteProvider(a)).value!.title, 'First, edited');
      await tearDownPage(tester);
    });

    testWidgets('a new note left empty is removed on Back', (tester) async {
      late int id;
      await show(tester, const NotesPage(), const Size(400, 800),
          seed: () async => id = await db.createUserNote(NoteKind.text));
      await settle(tester);
      container.read(selectedNoteProvider.notifier).select(id);
      await settle(tester);
      expect(find.byType(NoteEditor), findsOneWidget);

      await tester.pageBack();
      await settle(tester);
      expect(container.read(userNotesProvider).value, isEmpty);
      await tearDownPage(tester);
    });
  });
}
