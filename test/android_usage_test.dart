import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasktrail/data/database.dart';
import 'package:tasktrail/features/activity/android_usage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tasktrail/usage-test');

  late AppDatabase db;
  late DateTime now;
  var access = true;
  final queries = <(int, int)>[];

  setUp(() {
    db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    now = DateTime(2026, 11, 25, 12);
    access = true;
    queries.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'hasAccess':
          return access;
        case 'query':
          final from = call.arguments['from'] as int;
          final to = call.arguments['to'] as int;
          queries.add((from, to));
          // Pretend Chrome was used for the last 10 minutes of the range.
          return [
            {
              'package': 'com.android.chrome',
              'label': 'Chrome',
              'start': to - 10 * 60 * 1000,
              'end': to,
            },
          ];
      }
      return null;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await db.close();
  });

  AndroidUsageImporter importer() => AndroidUsageImporter(
        db: db,
        usage: AndroidUsage(channel: channel),
        clock: () => now,
      );

  test('first import looks back a week and stores app names', () async {
    expect(await importer().importNow(), isTrue);
    expect(queries.single.$1,
        now.subtract(const Duration(days: 7)).millisecondsSinceEpoch);
    final seg = (await db.select(db.appUsageSegments).get()).single;
    expect(seg.appName, 'Chrome');
    expect(seg.windowTitle, 'com.android.chrome');
    expect(seg.endedAt.difference(seg.startedAt), const Duration(minutes: 10));
  });

  test('each import continues where the last stopped, so nothing is counted twice', () async {
    final i = importer();
    await i.importNow();
    final firstEnd = now;
    now = now.add(const Duration(hours: 1));
    await i.importNow();
    expect(queries, hasLength(2));
    expect(queries[1].$1, firstEnd.millisecondsSinceEpoch);
    expect(queries[1].$2, now.millisecondsSinceEpoch);
    expect(await db.select(db.appUsageSegments).get(), hasLength(2));
  });

  test('without Usage access nothing is read', () async {
    access = false;
    expect(await importer().importNow(), isFalse);
    expect(queries, isEmpty);
    expect(await db.select(db.appUsageSegments).get(), isEmpty);
  });
}
