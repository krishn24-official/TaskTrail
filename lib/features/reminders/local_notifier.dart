import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/errors.dart';
import 'reminders.dart';

/// Shows reminders as system notifications (Windows toast, Android, etc.).
/// Notifications are created locally by the OS; no server is involved.
class LocalNotifier {
  LocalNotifier({this.onTap});

  /// Called with the task id when the user clicks a notification.
  final void Function(int taskId)? onTap;

  final _plugin = FlutterLocalNotificationsPlugin();
  Future<bool>? _ready;

  Future<bool> init() => _ready ??= _init();

  Future<bool> _init() async {
    try {
      final ok = await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          macOS: DarwinInitializationSettings(),
          linux: LinuxInitializationSettings(defaultActionName: 'Open task'),
          windows: WindowsInitializationSettings(
            appName: 'TaskTrail',
            appUserModelId: 'TaskTrail.TaskTrail.Desktop.1',
            guid: '6f1c3a52-9e4b-4d27-8a61-2b7e5c90d4f3',
          ),
        ),
        onDidReceiveNotificationResponse: (r) {
          final id = int.tryParse(r.payload ?? '');
          if (id != null) onTap?.call(id);
        },
      );
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      // If clicking a reminder is what started the app, open that task.
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        final id = int.tryParse(launch!.notificationResponse?.payload ?? '');
        if (id != null) onTap?.call(id);
      }
      return ok ?? false;
    } catch (e) {
      debugPrint('Notifications unavailable: ${describeError(e)}');
      return false;
    }
  }

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'reminders',
      'Task reminders',
      channelDescription: 'Reminders before a planned task starts',
      importance: Importance.high,
      priority: Priority.high,
    ),
    macOS: DarwinNotificationDetails(),
    linux: LinuxNotificationDetails(),
    windows: WindowsNotificationDetails(),
  );

  /// Shows [r] now (desktop: the app checks while it is open).
  Future<void> show(DueReminder r) async {
    if (!await init()) return;
    await _plugin.show(
      id: r.notificationId,
      title: r.title,
      body: r.body,
      payload: '${r.task.id}',
      notificationDetails: _details,
    );
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  /// Whether Android lets us fire reminders at the exact minute. Without
  /// this, Android may delay them by a few minutes to save battery.
  Future<bool> canUseExactTimes() async =>
      await init() && (await _android?.canScheduleExactNotifications() ?? false);

  /// Opens Android's "Alarms & reminders" setting for TaskTrail.
  Future<void> requestExactTimes() async {
    if (await init()) await _android?.requestExactAlarmsPermission();
  }

  /// Android: hands [reminders] to the system alarm service so they fire
  /// even when TaskTrail is closed (and after a reboot). Anything scheduled
  /// earlier that is no longer wanted (task done, started, deleted or
  /// rescheduled) is cancelled. Everything stays on the device.
  Future<void> syncScheduled(List<DueReminder> reminders) async {
    if (!await init()) return;
    final mode = await canUseExactTimes()
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
    final wanted = {for (final r in reminders) r.notificationId};
    for (final pending in await _plugin.pendingNotificationRequests()) {
      if (!wanted.contains(pending.id)) await _plugin.cancel(id: pending.id);
    }
    for (final r in reminders) {
      await _plugin.zonedSchedule(
        id: r.notificationId,
        // An absolute moment, so the device's time zone doesn't matter.
        scheduledDate: tz.TZDateTime.from(r.at, tz.UTC),
        notificationDetails: _details,
        androidScheduleMode: mode,
        title: r.title,
        body: r.body,
        payload: '${r.task.id}',
      );
    }
  }
}
