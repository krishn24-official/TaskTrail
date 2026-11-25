import 'package:intl/intl.dart';

/// `01:02:03`
String formatClock(Duration d) {
  if (d.isNegative) d = Duration.zero;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

/// `1h 23m`, `12m`, `45s`
String formatShort(Duration d) {
  if (d.isNegative) d = Duration.zero;
  if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
  if (d.inMinutes > 0) return '${d.inMinutes}m';
  return '${d.inSeconds}s';
}

final _time = DateFormat.jm();
final _date = DateFormat.yMMMEd();

String formatTime(DateTime t) => _time.format(t);
String formatDate(DateTime t) => _date.format(t);

DateTime startOfDay(DateTime t) => DateTime(t.year, t.month, t.day);

/// "Today", "Tomorrow", "Yesterday" or "Mon, Nov 23".
String formatDay(DateTime t, {DateTime? now}) {
  final diff = startOfDay(t).difference(startOfDay(now ?? DateTime.now())).inDays;
  return switch (diff) {
    0 => 'Today',
    1 => 'Tomorrow',
    -1 => 'Yesterday',
    _ => DateFormat.MMMEd().format(t),
  };
}

/// "Today 3:00 PM", "Tomorrow 9:30 AM", "Mon, Nov 23 3:00 PM".
String formatWhen(DateTime t, {DateTime? now}) => '${formatDay(t, now: now)} ${formatTime(t)}';

/// 360 -> "6:00 AM" (minutes after midnight, as a local time of day).
String formatMinuteOfDay(int minutes) =>
    formatTime(DateTime(2000, 1, 1, minutes ~/ 60, minutes % 60));

/// "Fri, Nov 20, 2026, 6:35 PM"
String formatWhenLong(DateTime t) => '${formatDate(t)}, ${formatTime(t)}';

/// "2026-11-20 18:35:00" for CSV files; empty for null.
String formatStamp(DateTime? t) =>
    t == null ? '' : DateFormat('yyyy-MM-dd HH:mm:ss').format(t);
