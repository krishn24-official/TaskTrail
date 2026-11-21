import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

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
      debugPrint('Notifications unavailable: $e');
      return false;
    }
  }

  Future<void> show(DueReminder r) async {
    if (!await init()) return;
    await _plugin.show(
      id: r.notificationId,
      title: r.title,
      body: r.body,
      payload: '${r.task.id}',
      notificationDetails: const NotificationDetails(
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
      ),
    );
  }
}
