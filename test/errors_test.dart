import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tasktrail/core/errors.dart';
import 'package:tasktrail/data/database.dart';

const _secret = 'hunter2-SECRET';

/// Makes the database reject a statement that carries [_secret] as a value.
Future<Object> _failingWrite(AppDatabase db) async {
  await db.customStatement('INSERT INTO settings (key, value) VALUES (?, ?)', ['k', _secret]);
  try {
    await db.customStatement('INSERT INTO settings (key, value) VALUES (?, ?)', ['k', _secret]);
  } catch (e) {
    return e;
  }
  fail('expected a UNIQUE constraint error');
}

void main() {
  test('database errors are described without the values in the query', () async {
    final db = AppDatabase(
        DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    addTearDown(db.close);

    final e = await _failingWrite(db);
    expect('$e', contains(_secret)); // the raw text really does leak
    expect(describeError(e), isNot(contains(_secret)));
    expect(describeError(e), contains('UNIQUE constraint failed'));
  });

  test('errors from the background database isolate are unwrapped too', () async {
    final dir = await Directory.systemTemp.createTemp('tasktrail_errors');
    final db = AppDatabase(
        NativeDatabase.createInBackground(File(p.join(dir.path, 'db.sqlite'))));
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    final e = await _failingWrite(db);
    expect(describeError(e), isNot(contains(_secret)));
    expect(describeError(e), startsWith('Database error'));
  });

  test('other errors are described as usual', () {
    expect(describeError(const FormatException('bad file')), contains('bad file'));
  });
}
