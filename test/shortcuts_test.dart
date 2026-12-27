import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tasktrail/core/shortcuts.dart';
import 'package:tasktrail/data/database.dart';
import 'package:tasktrail/data/providers.dart';
import 'package:tasktrail/features/sessions/pause_dialog.dart';

/// Ctrl on Windows/Linux, Cmd on macOS, as [modShortcut] expects.
final _modKey = shortcutMod == 'Cmd' ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key,
    {List<LogicalKeyboardKey> held = const [], String? character}) async {
  for (final h in held) {
    await tester.sendKeyDownEvent(h);
  }
  await tester.sendKeyDownEvent(key, character: character);
  await tester.sendKeyUpEvent(key);
  for (final h in held.reversed) {
    await tester.sendKeyUpEvent(h);
  }
  await tester.pump();
}

void main() {
  group('AppShortcuts', () {
    late List<String> calls;
    late TextEditingController text;

    Future<void> show(WidgetTester tester) async {
      calls = [];
      text = TextEditingController();
      addTearDown(text.dispose);
      await tester.pumpWidget(MaterialApp(
        home: AppShortcuts(
          onNew: () => calls.add('new'),
          onNewNote: () => calls.add('note'),
          onToggleTimer: () => calls.add('timer'),
          onShowShortcuts: () => calls.add('help'),
          onSelectTab: (i) => calls.add('tab $i'),
          child: Scaffold(body: Column(children: [TextField(controller: text)])),
        ),
      ));
      await tester.pump();
    }

    testWidgets('Space toggles the timer, but types inside a text field', (tester) async {
      await show(tester);
      await _press(tester, LogicalKeyboardKey.space, character: ' ');
      expect(calls, ['timer']);

      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'a');
      await _press(tester, LogicalKeyboardKey.space, character: ' ');
      expect(calls, ['timer'], reason: 'Space belongs to the text field');

      // Ctrl+Space works while typing.
      await _press(tester, LogicalKeyboardKey.space, held: [_modKey]);
      expect(calls, ['timer', 'timer']);
    });

    testWidgets('holding Space flips the timer only once', (tester) async {
      await show(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      expect(calls, ['timer']);
    });

    testWidgets('Alt + first letter opens a tab, also while typing', (tester) async {
      await show(tester);
      for (final k in [
        LogicalKeyboardKey.keyT,
        LogicalKeyboardKey.keyN,
        LogicalKeyboardKey.keyC,
        LogicalKeyboardKey.keyA,
        LogicalKeyboardKey.keyD,
      ]) {
        await _press(tester, k, held: [LogicalKeyboardKey.altLeft]);
      }
      expect(calls, ['tab 0', 'tab 1', 'tab 2', 'tab 3', 'tab 4']);

      await tester.tap(find.byType(TextField));
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.keyC, held: [LogicalKeyboardKey.altLeft]);
      expect(calls.last, 'tab 2');
    });

    testWidgets('each tab letter is the first letter of its label', (tester) async {
      for (final t in appTabs) {
        expect(t.key.keyLabel.toLowerCase(), t.label[0].toLowerCase(), reason: t.label);
      }
    });

    testWidgets('Ctrl+digit still opens tabs by position', (tester) async {
      await show(tester);
      await _press(tester, LogicalKeyboardKey.digit3, held: [_modKey]);
      expect(calls, ['tab 2']);
    });

    testWidgets('Ctrl+N and Ctrl+Shift+N', (tester) async {
      await show(tester);
      await _press(tester, LogicalKeyboardKey.keyN, held: [_modKey]);
      await _press(tester, LogicalKeyboardKey.keyN,
          held: [_modKey, LogicalKeyboardKey.shiftLeft]);
      expect(calls, ['new', 'note']);
    });

    testWidgets('? shows the list, but types inside a text field', (tester) async {
      await show(tester);
      await _press(tester, LogicalKeyboardKey.slash,
          held: [LogicalKeyboardKey.shiftLeft], character: '?');
      expect(calls, ['help']);

      await tester.tap(find.byType(TextField));
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.slash,
          held: [LogicalKeyboardKey.shiftLeft], character: '?');
      expect(calls, ['help']);

      await _press(tester, LogicalKeyboardKey.slash, held: [_modKey]);
      expect(calls, ['help', 'help']);
    });

    testWidgets('after leaving a text field, plain keys work again', (tester) async {
      await show(tester);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.space, character: ' ');
      expect(calls, ['timer']);
    });

    testWidgets('shortcuts do not reach the window from a dialog', (tester) async {
      await show(tester);
      showDialog<void>(
        context: tester.element(find.byType(TextField)),
        builder: (_) => const AlertDialog(content: Text('Hi')),
      );
      await tester.pumpAndSettle();
      await _press(tester, LogicalKeyboardKey.space, character: ' ');
      await _press(tester, LogicalKeyboardKey.keyN, held: [_modKey]);
      expect(calls, isEmpty);
    });
  });

  group('toggleTimer', () {
    late AppDatabase db;
    late ProviderContainer container;

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> show(WidgetTester tester, {required Future<void> Function() seed}) async {
      db = AppDatabase(
          DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      await tester.runAsync(seed);
      container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                  onPressed: () => toggleTimer(context, ref), child: const Text('toggle')),
            ),
          ),
        ),
      ));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
        container.dispose();
        await tester.runAsync(db.close);
      });
    }

    Future<void> toggle(WidgetTester tester) async {
      await tester.tap(find.text('toggle'));
      await settle(tester);
    }

    testWidgets('with nothing selected, it says what to do', (tester) async {
      await show(tester, seed: () async => db.addTask('Write report'));
      await toggle(tester);
      expect(find.textContaining('Select a task first'), findsOneWidget);
      expect(await tester.runAsync(db.runningSession), isNull);
    });

    testWidgets('starts the selected task', (tester) async {
      late int id;
      await show(tester, seed: () async => id = await db.addTask('Write report'));
      container.read(selectedTaskProvider.notifier).select(id);
      await toggle(tester);
      expect((await tester.runAsync(db.runningSession))?.taskId, id);
    });

    testWidgets('pauses the running timer and asks for a reason', (tester) async {
      late int id;
      await show(tester, seed: () async {
        id = await db.addTask('Write report');
        await db.startSession(id);
      });
      await toggle(tester);
      expect(await tester.runAsync(db.runningSession), isNull);
      expect(find.byType(PauseReasonDialog), findsOneWidget);
    });

    testWidgets('does not start a finished task', (tester) async {
      late int id;
      await show(tester, seed: () async {
        id = await db.addTask('Write report');
        await db.setTaskDone(id, true);
      });
      container.read(selectedTaskProvider.notifier).select(id);
      await toggle(tester);
      expect(find.textContaining('This task is done'), findsOneWidget);
      expect(await tester.runAsync(db.runningSession), isNull);
    });
  });
}
