import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'errors.dart';

/// A small local log file for diagnosing problems. It stays on this device
/// (in the app's support folder) and is never sent anywhere.
///
/// Everything written with [debugPrint], plus uncaught errors, is appended.
/// When the file passes 1 MB it is moved to `tasktrail.log.1`, so at most
/// about 2 MB is kept.
class AppLog {
  AppLog._();

  static const _maxBytes = 1024 * 1024;
  static const _rotateCheckEvery = 200;
  static File? _file;
  static int _writes = 0;

  /// Set while Flutter prints an error report to the console; that report
  /// holds raw error text, so it isn't copied into the file.
  static bool _consoleOnly = false;

  /// Folder holding the log files, once [init] has run.
  static String? folder;

  static Future<void> init() async {
    try {
      final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'logs'));
      await dir.create(recursive: true);
      _file = File(p.join(dir.path, 'tasktrail.log'));
      _rotateIfLarge();
      folder = dir.path;
    } catch (_) {
      // No log file; the app still works.
    }

    final printToConsole = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      printToConsole(message, wrapWidth: wrapWidth);
      if (message != null && !_consoleOnly) write(message);
    };
    FlutterError.onError = (details) {
      // The console report includes the raw error text (for a database
      // error, the values in the query), so it stays out of the file.
      _consoleOnly = true;
      try {
        FlutterError.presentError(details);
      } finally {
        _consoleOnly = false;
      }
      write('Flutter error: ${describeError(details.exception)}\n${details.stack}');
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      write('Uncaught error: ${describeError(error)}\n$stack');
      return true;
    };
    write('--- TaskTrail started ---');
  }

  static void write(String message) {
    final f = _file;
    if (f == null) return;
    try {
      // The app can run in the tray for weeks, so check the size as it
      // goes, not only at startup.
      if (++_writes % _rotateCheckEvery == 0) _rotateIfLarge();
      f.writeAsStringSync('${DateTime.now().toIso8601String()}  $message\n',
          mode: FileMode.append);
    } catch (_) {
      // Logging must never break the app.
    }
  }

  /// Moves the log to `tasktrail.log.1` once it passes [_maxBytes].
  static void _rotateIfLarge() {
    final f = _file;
    if (f == null || !f.existsSync() || f.lengthSync() <= _maxBytes) return;
    final old = File('${f.path}.1');
    if (old.existsSync()) old.deleteSync();
    f.renameSync(old.path);
  }
}
