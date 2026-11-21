import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tasktrail/core/links.dart';
import 'package:tasktrail/data/data_management.dart';
import 'package:tasktrail/data/database.dart';

void main() {
  group('links', () {
    test('finds links and drops trailing punctuation', () {
      final found = findLinks('See https://a.com/x?y=1. Also www.b.org, and (https://c.io).');
      expect(found.map((l) => l.text), ['https://a.com/x?y=1', 'www.b.org', 'https://c.io']);
    });

    test('only web addresses can be opened', () {
      expect(toWebUri('example.com').toString(), 'https://example.com');
      expect(toWebUri('www.x.com/a').toString(), 'https://www.x.com/a');
      expect(toWebUri('http://x.com')?.scheme, 'http');
      expect(toWebUri('javascript:alert(1)'), isNull);
      expect(toWebUri('file:///C:/secret.txt'), isNull);
      expect(toWebUri(''), isNull);
    });
  });

  late Directory tmp;
  late AppDatabase db;
  late DataManager dm;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tasktrail_notes');
    db = AppDatabase(DatabaseConnection(NativeDatabase(File(p.join(tmp.path, 'db.sqlite'))),
        closeStreamsSynchronously: true));
    dm = DataManager(db);
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('notes: create, edit, pin order, task link survives task deletion', () async {
    final task = await db.addTask('Launch');
    final a = await db.createUserNote(NoteKind.text, taskId: task);
    final b = await db.createUserNote(NoteKind.link);
    await db.updateUserNote(a, const UserNotesCompanion(title: Value('Plan'), body: Value('x')));
    await db.updateUserNote(b, const UserNotesCompanion(url: Value('example.com')));
    await db.setUserNotePinned(a, true);

    final list = await db.watchUserNotes().first;
    expect(list.first.id, a); // pinned first
    expect((await db.watchUserNotesForTask(task).first).single.title, 'Plan');

    await db.deleteTask(task);
    final kept = await db.watchUserNote(a).first;
    expect(kept, isNotNull);
    expect(kept!.taskId, isNull);
  });

  test('exports include notes but never password notes', () async {
    final task = await db.addTask('Launch');
    final text = await db.createUserNote(NoteKind.text, taskId: task);
    await db.updateUserNote(text, const UserNotesCompanion(
        title: Value('Checklist'), body: Value('docs at https://docs.example.com')));
    final pw = await db.createUserNote(NoteKind.password, taskId: task);
    await db.updateUserNote(pw, const UserNotesCompanion(
        title: Value('Server login'), username: Value('admin'), secret: Value('hunter2-SECRET')));

    final r = await dm.export(tmp.path);
    expect(r.files, containsAll(['my_notes.csv', 'my_notes.html']));
    for (final f in r.files) {
      final content = File(p.join(r.folder, f)).readAsStringSync();
      expect(content, isNot(contains('hunter2-SECRET')), reason: f);
      expect(content, isNot(contains('Server login')), reason: f);
    }
    final report = File(p.join(r.folder, 'task_report.csv')).readAsStringSync();
    expect(report, contains('Linked note'));
    expect(report, contains('Checklist'));
    final html = File(p.join(r.folder, 'my_notes.html')).readAsStringSync();
    expect(html, contains('<a href="https://docs.example.com"'));

    // www. links are clickable in reports too, using the same rules as the app.
    final n2 = await db.createUserNote(NoteKind.text);
    await db.updateUserNote(n2, const UserNotesCompanion(body: Value('see www.example.org.')));
    final r2 = await dm.export(tmp.path, now: DateTime(2031));
    final html2 = File(p.join(r2.folder, 'my_notes.html')).readAsStringSync();
    expect(html2, contains('<a href="https://www.example.org"'));
    expect(html, contains('1 password notes not included'));

    final none = await dm.export(tmp.path, includeMyNotes: false, now: DateTime(2030));
    expect(none.files, isNot(contains('my_notes.csv')));
  });

  test('backup and restore include notes', () async {
    final n = await db.createUserNote(NoteKind.text);
    await db.updateUserNote(n, const UserNotesCompanion(title: Value('Keep')));
    final backup = p.join(tmp.path, 'b.sqlite');
    await dm.backupTo(backup);
    await db.deleteUserNote(n);
    await dm.restoreFrom(backup, safetyCopyPath: p.join(tmp.path, 's.sqlite'));
    expect((await db.watchUserNotes().first).single.title, 'Keep');
  });
}
