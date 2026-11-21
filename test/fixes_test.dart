import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection, Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tasktrail/data/database.dart';
import 'package:tasktrail/data/providers.dart';
import 'package:tasktrail/features/activity/activity_providers.dart';
import 'package:tasktrail/features/notes/notes_page.dart';
import 'package:tasktrail/features/notes/vault.dart';

AppDatabase memoryDb() =>
    AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));

/// The schema as version 1 of the app created it.
const _v1Schema = [
  'CREATE TABLE tasks (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
      'title TEXT NOT NULL, description TEXT NOT NULL DEFAULT \'\', '
      'status INTEGER NOT NULL DEFAULT 0, '
      "created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)), "
      'completed_at INTEGER NULL)',
  'CREATE TABLE sessions (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
      'task_id INTEGER NOT NULL REFERENCES tasks (id) ON DELETE CASCADE, '
      'started_at INTEGER NOT NULL, ended_at INTEGER NULL)',
  'CREATE TABLE session_notes (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
      'session_id INTEGER NOT NULL REFERENCES sessions (id) ON DELETE CASCADE, '
      'created_at INTEGER NOT NULL, body TEXT NOT NULL)',
  'CREATE TABLE app_usage_segments (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
      'app_name TEXT NOT NULL, window_title TEXT NOT NULL DEFAULT \'\', '
      'started_at INTEGER NOT NULL, ended_at INTEGER NOT NULL)',
  "INSERT INTO tasks (id, title, status, created_at) VALUES (1, 'Old task', 0, 1767225600)",
  'INSERT INTO sessions (task_id, started_at, ended_at) VALUES (1, 1767225600, 1767229200)',
];

Future<Map<String, Set<String>>> schemaOf(AppDatabase db) async {
  final out = <String, Set<String>>{};
  final tables = await db
      .customSelect("SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%'")
      .get();
  for (final t in tables) {
    final name = t.read<String>('name');
    out['table $name'] = {
      for (final c in await db.customSelect('PRAGMA table_info($name)').get())
        c.read<String>('name'),
    };
  }
  out['indexes'] = {
    for (final r in await db
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'index' "
            "AND name NOT LIKE 'sqlite_%'")
        .get())
      r.read<String>('name'),
  };
  return out;
}

class _UnlockedVault extends Vault {
  @override
  bool build() => true;
}

void main() {
  for (final hadIndex in [false, true]) {
    test('upgrading a v1 database (${hadIndex ? 'with' : 'without'} usage index) '
        'matches a fresh install and keeps data', () async {
      final dir = await Directory.systemTemp.createTemp('tasktrail_migrate');
      final file = File(p.join(dir.path, 'v1.sqlite'));
      var created = false;
      final old = AppDatabase(DatabaseConnection(
        NativeDatabase(file, setup: (raw) {
          if (created) return;
          created = true;
          for (final sql in _v1Schema) {
            raw.execute(sql);
          }
          if (hadIndex) {
            raw.execute(
                'CREATE INDEX usage_time_idx ON app_usage_segments (started_at, ended_at)');
          }
          raw.execute('PRAGMA user_version = 1');
        }),
        closeStreamsSynchronously: true,
      ));
      final fresh = memoryDb();
      try {
        expect(await schemaOf(old), await schemaOf(fresh));
        final task = (await old.select(old.tasks).get()).single;
        expect(task.title, 'Old task');
        expect(task.plannedStart, isNull);
        expect((await old.select(old.sessions).get()).single.pauseReason, isNull);
        expect((await old.customSelect('PRAGMA user_version').getSingle()).data.values.first,
            old.schemaVersion);
      } finally {
        await old.close();
        await fresh.close();
        await dir.delete(recursive: true);
      }
    });
  }

  test('turning tracking off survives a restart', () async {
    final db = memoryDb();
    addTearDown(db.close);

    final first = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    expect(await first.read(trackingEnabledProvider.future), isTrue);
    await first.read(trackingEnabledProvider.notifier).set(false);
    first.dispose();

    final second = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    addTearDown(second.dispose);
    expect(await second.read(trackingEnabledProvider.future), isFalse);
  });

  testWidgets('password notes locking mid-edit saves the draft', (tester) async {
    final db = memoryDb();
    late int id;
    await tester.runAsync(() async {
      id = await db.createUserNote(NoteKind.password);
      await db.updateUserNote(id, const UserNotesCompanion(title: Value('Bank')));
    });
    final container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      vaultProvider.overrideWith(_UnlockedVault.new),
    ]);

    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Scaffold(body: NoteEditor(noteId: id))),
    ));
    await settle();

    await tester.tap(find.text('Edit'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'typed-but-not-saved');

    container.read(vaultProvider.notifier).lock(); // e.g. timeout or app minimised
    await settle();
    await settle();

    final saved = await tester.runAsync(() => db.watchUserNote(id).first);
    expect(saved!.secret, 'typed-but-not-saved');
    expect(find.text('Password notes are locked'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.runAsync(db.close);
  });
}
