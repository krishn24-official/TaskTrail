import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/errors.dart';
import '../../data/database.dart';

/// Android app usage, read from the system (Settings → Usage access).
///
/// Android already records which app is on screen; with the user's
/// permission TaskTrail reads that record on the phone and stores it in the
/// same table as Windows activity. Nothing is sent anywhere. Android gives
/// app names only — no window titles.
class AndroidUsage {
  AndroidUsage({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('tasktrail/usage');

  final MethodChannel _channel;

  /// Whether Usage access is turned on for TaskTrail.
  Future<bool> hasAccess() async => await _channel.invokeMethod<bool>('hasAccess') ?? false;

  /// Opens TaskTrail's own switch in Settings → Usage access.
  Future<void> openSettings() => _channel.invokeMethod<void>('openSettings');

  /// App stretches in [from, to).
  Future<List<({String package, String label, DateTime start, DateTime end})>> query(
      DateTime from, DateTime to) async {
    final raw = await _channel.invokeListMethod<Map<Object?, Object?>>('query', {
          'from': from.millisecondsSinceEpoch,
          'to': to.millisecondsSinceEpoch,
        }) ??
        const [];
    return [
      for (final m in raw)
        (
          package: m['package']! as String,
          label: m['label']! as String,
          start: DateTime.fromMillisecondsSinceEpoch((m['start']! as num).toInt()),
          end: DateTime.fromMillisecondsSinceEpoch((m['end']! as num).toInt()),
        ),
    ];
  }
}

/// Copies new usage from Android into the database. Each run continues
/// where the last one stopped, so nothing is counted twice.
class AndroidUsageImporter {
  AndroidUsageImporter({required this.db, AndroidUsage? usage, DateTime Function()? clock})
      : usage = usage ?? AndroidUsage(),
        _clock = clock ?? DateTime.now;

  static const _kImportedUntil = 'android_usage_imported_until';

  /// On the first run, how far back to look. Android keeps about a week.
  static const firstImportDays = 7;

  final AppDatabase db;
  final AndroidUsage usage;
  final DateTime Function() _clock;
  bool _busy = false;

  /// Imports everything since the last run. Returns false if Usage access
  /// is off (nothing to read).
  Future<bool> importNow() async {
    if (_busy) return true;
    _busy = true;
    try {
      if (!await usage.hasAccess()) return false;
      final now = _clock();
      final saved = int.tryParse(await db.getSetting(_kImportedUntil) ?? '');
      final from = saved != null
          ? DateTime.fromMillisecondsSinceEpoch(saved)
          : now.subtract(const Duration(days: firstImportDays));
      if (!now.isAfter(from)) return true;

      final segments = await usage.query(from, now);
      await db.transaction(() async {
        for (final s in segments) {
          await db.into(db.appUsageSegments).insert(AppUsageSegmentsCompanion.insert(
                appName: s.label,
                windowTitle: Value(s.package),
                startedAt: s.start,
                endedAt: s.end,
              ));
        }
        await db.setSetting(_kImportedUntil, '${now.millisecondsSinceEpoch}');
      });
      return true;
    } catch (e) {
      debugPrint('Importing Android usage failed: ${describeError(e)}');
      return true;
    } finally {
      _busy = false;
    }
  }
}
