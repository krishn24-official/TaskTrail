import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as w;

import 'activity_probe.dart';

/// Polls the Windows foreground window. Everything stays in memory and is
/// handed to the recorder, which saves it to the local database only.
class WindowsActivityProbe implements ActivityProbe {
  @override
  ForegroundApp? current() {
    final hwnd = w.GetForegroundWindow();
    if (hwnd.address == 0) return null;
    final title = _windowTitle(hwnd);
    final exe = _processName(hwnd);
    if (exe == null && title.isEmpty) return null;
    return ForegroundApp(appName: exe ?? 'Unknown', windowTitle: title);
  }

  @override
  Duration idleTime() {
    final info = calloc<w.LASTINPUTINFO>();
    try {
      info.ref.cbSize = sizeOf<w.LASTINPUTINFO>();
      if (!w.GetLastInputInfo(info)) return Duration.zero;
      // Both values are 32-bit tick counts that wrap after ~49 days.
      final ms = (w.GetTickCount() - info.ref.dwTime) & 0xFFFFFFFF;
      return Duration(milliseconds: ms);
    } finally {
      calloc.free(info);
    }
  }

  String _windowTitle(w.HWND hwnd) {
    final len = w.GetWindowTextLength(hwnd).value;
    if (len <= 0) return '';
    final buf = calloc<Uint16>(len + 1).cast<Utf16>();
    try {
      final copied = w.GetWindowText(hwnd, w.PWSTR(buf), len + 1).value;
      return copied <= 0 ? '' : buf.toDartString(length: copied);
    } finally {
      calloc.free(buf);
    }
  }

  String? _processName(w.HWND hwnd) {
    final pid = calloc<Uint32>();
    final size = calloc<Uint32>();
    const capacity = 1024;
    final buf = calloc<Uint16>(capacity).cast<Utf16>();
    try {
      w.GetWindowThreadProcessId(hwnd, pid);
      if (pid.value == 0) return null;
      final process =
          w.OpenProcess(w.PROCESS_QUERY_LIMITED_INFORMATION, false, pid.value)
              .value;
      if (process.address == 0) return null;
      try {
        size.value = capacity;
        final ok = w.QueryFullProcessImageName(
                process, w.PROCESS_NAME_WIN32, w.PWSTR(buf), size)
            .value;
        if (!ok) return null;
        final path = buf.toDartString(length: size.value);
        return path.split(RegExp(r'[\\/]')).last;
      } finally {
        w.CloseHandle(process);
      }
    } finally {
      calloc.free(pid);
      calloc.free(size);
      calloc.free(buf);
    }
  }
}
