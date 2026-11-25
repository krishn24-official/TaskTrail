import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import 'activity_probe.dart';
import 'activity_recorder.dart';
import 'android_usage.dart';

const _kTrackingEnabled = 'tracking_enabled';

/// Whether app activity is being recorded. Defaults to on; the user's
/// choice is saved so turning it off survives a restart.
class TrackingEnabled extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      await ref.watch(databaseProvider).getSetting(_kTrackingEnabled) != '0';

  Future<void> set(bool value) async {
    state = AsyncData(value);
    await ref.read(databaseProvider).setSetting(_kTrackingEnabled, value ? '1' : '0');
  }
}

final trackingEnabledProvider =
    AsyncNotifierProvider<TrackingEnabled, bool>(TrackingEnabled.new);

/// Windows records the foreground window itself; Android reads the
/// system's usage record (with Usage access).
final trackingSupportedProvider =
    Provider<bool>((ref) => Platform.isAndroid || createPlatformProbe() != null);

final androidUsageProvider = Provider<AndroidUsage>((ref) => AndroidUsage());

/// Whether Usage access is on (Android). Re-checked when the app resumes,
/// e.g. after the user comes back from Settings.
final usageAccessProvider = FutureProvider.autoDispose<bool>(
  (ref) => Platform.isAndroid ? ref.watch(androidUsageProvider).hasAccess() : Future.value(true),
);

/// Android: imports usage while tracking is on — at start, whenever the app
/// comes back to the foreground, and every few minutes while it's open.
final androidUsageImporterProvider = Provider<AndroidUsageImporter?>((ref) {
  if (!Platform.isAndroid || ref.watch(trackingEnabledProvider).value != true) return null;
  final importer = AndroidUsageImporter(
    db: ref.watch(databaseProvider),
    usage: ref.watch(androidUsageProvider),
  );
  unawaited(importer.importNow());
  final timer = Timer.periodic(const Duration(minutes: 5), (_) => importer.importNow());
  final lifecycle = AppLifecycleListener(onResume: () {
    ref.invalidate(usageAccessProvider);
    unawaited(importer.importNow());
  });
  ref.onDispose(() {
    timer.cancel();
    lifecycle.dispose();
  });
  return importer;
});

/// Runs the recorder while tracking is enabled and supported. Nothing is
/// recorded until the saved setting has loaded.
final activityRecorderProvider = Provider<ActivityRecorder?>((ref) {
  if (ref.watch(trackingEnabledProvider).value != true) return null;
  final probe = createPlatformProbe();
  if (probe == null) return null;
  final recorder =
      ActivityRecorder(db: ref.watch(databaseProvider), probe: probe)..start();
  ref.onDispose(recorder.stop);
  return recorder;
});
