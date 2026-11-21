import '../../data/database.dart';

class AppUsageSummary {
  AppUsageSummary(this.appName);

  final String appName;
  Duration total = Duration.zero;

  /// Time per window title, e.g. per browser tab or document.
  final Map<String, Duration> titles = {};

  List<MapEntry<String, Duration>> get sortedTitles =>
      titles.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
}

/// Label for time that only survives as a daily total after clean-up.
const summarisedTitle = '(details removed by clean-up)';

/// Adds summarised daily totals into [summaries] and re-sorts.
List<AppUsageSummary> addDailyTotals(
    List<AppUsageSummary> summaries, Iterable<DailyAppUsage> daily) {
  if (daily.isEmpty) return summaries;
  final byApp = {for (final s in summaries) s.appName: s};
  for (final d in daily) {
    final s = byApp.putIfAbsent(d.appName, () => AppUsageSummary(d.appName));
    final t = Duration(seconds: d.seconds);
    s.total += t;
    s.titles[summarisedTitle] = (s.titles[summarisedTitle] ?? Duration.zero) + t;
  }
  return byApp.values.toList()..sort((a, b) => b.total.compareTo(a.total));
}

/// Adds up [segments] per app, counting only the part inside [from, to).
List<AppUsageSummary> summarizeUsage(
  Iterable<AppUsageSegment> segments,
  DateTime from,
  DateTime to,
) {
  final byApp = <String, AppUsageSummary>{};
  for (final s in segments) {
    final start = s.startedAt.isBefore(from) ? from : s.startedAt;
    final end = s.endedAt.isAfter(to) ? to : s.endedAt;
    final d = end.difference(start);
    if (d <= Duration.zero) continue;
    final summary = byApp.putIfAbsent(s.appName, () => AppUsageSummary(s.appName));
    summary.total += d;
    final title = s.windowTitle.isEmpty ? '(no title)' : s.windowTitle;
    summary.titles[title] = (summary.titles[title] ?? Duration.zero) + d;
  }
  return byApp.values.toList()..sort((a, b) => b.total.compareTo(a.total));
}
