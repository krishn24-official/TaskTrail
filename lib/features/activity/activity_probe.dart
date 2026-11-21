import 'dart:io';

import 'windows_activity_probe.dart';

/// The app currently in the foreground.
class ForegroundApp {
  const ForegroundApp({required this.appName, required this.windowTitle});

  /// Executable name, e.g. `chrome.exe`.
  final String appName;
  final String windowTitle;
}

/// Reads what the user is doing right now. One implementation per platform.
abstract interface class ActivityProbe {
  ForegroundApp? current();

  /// Time since the last keyboard/mouse input.
  Duration idleTime();
}

/// Returns the probe for this platform, or null if tracking is not
/// supported here yet.
ActivityProbe? createPlatformProbe() {
  if (Platform.isWindows) return WindowsActivityProbe();
  return null;
}

/// Leading markers that change without the user switching window: unread
/// counters like "(3) " or "[12] ", and unsaved-file markers "● ", "• ", "*".
final _titleNoise = RegExp(r'^(?:\(\d+\+?\)|\[\d+\+?\]|[•●*])\s*');

/// "(3) Inbox - Gmail" -> "Inbox - Gmail", so a changing counter doesn't
/// start a new activity record every time.
String normalizeWindowTitle(String title) {
  var s = title.trim();
  for (var m = _titleNoise.firstMatch(s); m != null && m.end > 0; m = _titleNoise.firstMatch(s)) {
    s = s.substring(m.end);
  }
  return s;
}

/// `chrome.exe` -> `Chrome`.
String prettyAppName(String appName) {
  var name = appName;
  if (name.toLowerCase().endsWith('.exe')) {
    name = name.substring(0, name.length - 4);
  }
  if (name.isEmpty) return appName;
  return name[0].toUpperCase() + name.substring(1);
}
