import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import 'activity_probe.dart';
import 'activity_recorder.dart';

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

final trackingSupportedProvider =
    Provider<bool>((ref) => createPlatformProbe() != null);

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
