import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/errors.dart';
import '../../data/database.dart';
import 'activity_probe.dart';

/// Samples the foreground app every [interval] and stores continuous
/// stretches as [AppUsageSegment]s. Idle time is not recorded.
class ActivityRecorder {
  ActivityRecorder({
    required this.db,
    required this.probe,
    this.interval = const Duration(seconds: 2),
    this.idleThreshold = const Duration(minutes: 2),
    this.flushInterval = const Duration(seconds: 15),
    this.maxTickGap = const Duration(minutes: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final ActivityProbe probe;
  final Duration interval;
  final Duration idleThreshold;

  /// How often an ongoing segment's end time is saved, so a crash loses
  /// at most this much.
  final Duration flushInterval;

  /// Ticks normally arrive every [interval]. A longer gap means the computer
  /// slept or the process was suspended, so the open segment is ended at the
  /// last tick instead of stretching across the gap.
  final Duration maxTickGap;
  final DateTime Function() _clock;

  Timer? _timer;
  bool _busy = false;
  int? _segmentId;
  String? _segmentKey;
  DateTime? _segmentStart;
  DateTime? _lastFlush;
  DateTime? _lastTick;

  bool get isRunning => _timer != null;

  void start() {
    _timer ??= Timer.periodic(interval, (_) => tick());
    tick();
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    await _closeSegment(_endBefore(_clock()));
    _lastTick = null;
  }

  /// [now], or the last tick if nothing was sampled for longer than
  /// [maxTickGap] (the computer slept), so the gap isn't counted.
  DateTime _endBefore(DateTime now) {
    final last = _lastTick;
    return last != null && now.difference(last) > maxTickGap ? last : now;
  }

  @visibleForTesting
  Future<void> tick() async {
    if (_busy) return;
    _busy = true;
    try {
      final now = _clock();
      final resumeEnd = _endBefore(now);
      _lastTick = now;
      if (resumeEnd != now) {
        // Woke from sleep: end the open segment where sampling stopped. A
        // new one starts below, because the segment key is now cleared.
        await _closeSegment(resumeEnd);
      }
      final idle = probe.idleTime();
      final isIdle = idle >= idleThreshold;
      final app = isIdle ? null : probe.current();
      // Counters like "(3) Inbox" are stripped so they don't split records.
      final title = app == null ? '' : normalizeWindowTitle(app.windowTitle);
      final key = app == null ? null : '${app.appName}\u0000$title';

      if (key != _segmentKey) {
        // When idle, end the segment at the user's last input, not now.
        await _closeSegment(isIdle ? now.subtract(idle) : now);
        if (app != null) {
          _segmentId =
              await db.startUsageSegment(app.appName, title, now);
          _segmentKey = key;
          _segmentStart = now;
          _lastFlush = now;
        }
      } else if (_segmentId != null &&
          now.difference(_lastFlush!) >= flushInterval) {
        await db.setUsageSegmentEnd(_segmentId!, now);
        _lastFlush = now;
      }
    } catch (e, st) {
      debugPrint('Activity tracking error: ${describeError(e)}\n$st');
    } finally {
      _busy = false;
    }
  }

  Future<void> _closeSegment(DateTime end) async {
    final id = _segmentId;
    final start = _segmentStart;
    _segmentId = null;
    _segmentKey = null;
    _segmentStart = null;
    if (id == null || start == null) return;
    await db.setUsageSegmentEnd(id, end.isBefore(start) ? start : end);
  }
}
