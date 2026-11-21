import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A small local log file for diagnosing problems. It stays on this device
/// (in the app's support folder) and is never sent anywhere.
///
/// Everything written with [debugPrint], plus uncaught errors, is appended.
/// When the file passes 1 MB it is moved to `tasktrail.log.1`, so at most
/// about 2 MB is kept.
class AppLog {
  AppLog._();

  static const _maxBytes = 1024 * 1024;
  static File? _file;

  /// Folder holding the log files, once [init] has run.
  static String? folder;

  static Future<void> init() async {
    try {
      final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'logs'));
      await dir.create(recursive: true);
      final file = File(p.join(dir.path, 'tasktrail.log'));
      if (await file.exists() && await file.length() > _maxBytes) {
        final old = File('${file.path}.1');
        if (await old.exists()) await old.delete();
        await file.rename(old.path);
      }
      _file = File(p.join(dir.path, 'tasktrail.log'));
      folder = dir.path;
    } catch (_) {
      // No log file; the app still works.
    }

    final printToConsole = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      printToConsole(message, wrapWidth: wrapWidth);
      if (message != null) write(message);
    };
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      write('Flutter error: ${details.exceptionAsString()}\n${details.stack}');
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      write('Uncaught error: $error\n$stack');
      return true;
    };
    write('--- TaskTrail started ---');
  }

  static void write(String message) {
    final f = _file;
    if (f == null) return;
    try {
      f.writeAsStringSync('${DateTime.now().toIso8601String()}  $message\n',
          mode: FileMode.append);
    } catch (_) {
      // Logging must never break the app.
    }
  }
}
