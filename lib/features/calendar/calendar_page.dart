import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../sessions/session_page.dart';

enum CalendarView { day, week, month }

const _hourHeight = 60.0;
const _gutterWidth = 56.0;
const _minBlockHeight = 22.0;

const _palette = [
  Color(0xFF5CC6B0),
  Color(0xFF8AA8F5),
  Color(0xFFF0A86E),
  Color(0xFFCBA0E0),
  Color(0xFFE8CF5A),
  Color(0xFFF08A9A),
  Color(0xFF7FCF7A),
  Color(0xFF6FC3E8),
];

/// Stable color per task, so the same task looks the same everywhere.
Color taskColor(int taskId) => _palette[taskId % _palette.length];

Color _onColor(Color c) =>
    ThemeData.estimateBrightnessForColor(c) == Brightness.dark ? Colors.white : Colors.black87;

DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

/// How long a planned task without an expected end is drawn.
const plannedDefaultLength = Duration(minutes: 30);

/// Something drawn on the calendar: either time that was tracked (a
/// session) or time a task is planned for. Clipped to the visible range.
class _Entry {
  _Entry._(this.session, this.task, this.taskId, this.start, this.end);

  _Entry.tracked(Session s, Task? task, DateTime now)
    : this._(s, task, s.taskId, s.startedAt, s.endedAt ?? now);

  /// All-day tasks cover their whole day; timed ones their planned span
  /// (30 minutes when there's no expected end).
  _Entry.planned(Task t)
    : this._(
        null,
        t,
        t.id,
        t.plannedAllDay ? startOfDay(t.plannedStart!) : t.plannedStart!,
        t.plannedAllDay
            ? _addDays(startOfDay(t.plannedStart!), 1)
            : t.plannedEnd ?? t.plannedStart!.add(plannedDefaultLength),
      );

  /// Null for a planned task.
  final Session? session;
  final Task? task;
  final int taskId;
  final DateTime start;
  final DateTime end;

  bool get planned => session == null;

  /// A planned task with a date but no time: shown in the "All day" row,
  /// not on the hour grid.
  bool get allDay => planned && (task?.plannedAllDay ?? false);
  bool get running => session != null && session!.endedAt == null;
  String get title => task?.title ?? 'Task';
  Color get color => taskColor(taskId);
  Duration get duration => end.difference(start);

  bool overlaps(DateTime from, DateTime to) => start.isBefore(to) && end.isAfter(from);

  /// This entry's part within one day, or null if it doesn't touch that day.
  _Entry? clipTo(DateTime day) {
    final dayEnd = _addDays(day, 1);
    if (!overlaps(day, dayEnd)) return null;
    return _Entry._(
      session,
      task,
      taskId,
      start.isBefore(day) ? day : start,
      end.isAfter(dayEnd) ? dayEnd : end,
    );
  }
}

/// Planned tasks starting on [day], earliest first.
List<_Entry> _plannedOn(List<_Entry> entries, DateTime day) {
  final dayEnd = _addDays(day, 1);
  return [
    for (final e in entries)
      if (e.planned && !e.start.isBefore(day) && e.start.isBefore(dayEnd)) e,
  ]..sort((a, b) => a.start.compareTo(b.start));
}

/// Per-task totals for [entries] within [day], longest first.
List<(Task?, int, Duration)> _dayTotals(List<_Entry> entries, DateTime day) {
  final totals = <int, (Task?, Duration)>{};
  for (final e in entries) {
    if (e.planned) continue; // only tracked time counts
    final c = e.clipTo(day);
    if (c == null) continue;
    final prev = totals[e.taskId];
    totals[e.taskId] = (e.task, (prev?.$2 ?? Duration.zero) + c.duration);
  }
  final list = [for (final t in totals.entries) (t.value.$1, t.key, t.value.$2)];
  list.sort((a, b) => b.$3.compareTo(a.$3));
  return list;
}

void _openSession(BuildContext context, Session s) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SessionPage(sessionId: s.id)));

class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({super.key});

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage> {
  CalendarView _view = CalendarView.day;
  DateTime _anchor = startOfDay(DateTime.now());
  bool _showPlanned = true;
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    _scheduleMidnight();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    super.dispose();
  }

  /// Follow the date change if the user was looking at today.
  void _scheduleMidnight() {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(next.difference(now) + const Duration(seconds: 1), () {
      if (mounted && _anchor == _addDays(next, -1)) setState(() => _anchor = next);
      _scheduleMidnight();
    });
  }

  DateTime _weekStart(DateTime d) {
    final first = MaterialLocalizations.of(context).firstDayOfWeekIndex; // 0 = Sunday
    final diff = (d.weekday % 7 - first) % 7;
    return _addDays(d, -diff);
  }

  (DateTime, DateTime) _range() => switch (_view) {
    CalendarView.day => (_anchor, _addDays(_anchor, 1)),
    CalendarView.week => (_weekStart(_anchor), _addDays(_weekStart(_anchor), 7)),
    CalendarView.month => (
      _weekStart(DateTime(_anchor.year, _anchor.month)),
      _addDays(_weekStart(DateTime(_anchor.year, _anchor.month)), 42),
    ),
  };

  void _shift(int dir) => setState(() {
    _anchor = switch (_view) {
      CalendarView.day => _addDays(_anchor, dir),
      CalendarView.week => _addDays(_anchor, 7 * dir),
      CalendarView.month => DateTime(_anchor.year, _anchor.month + dir),
    };
  });

  void _openDay(DateTime day) => setState(() {
    _anchor = day;
    _view = CalendarView.day;
  });

  String _title(DateTime from, DateTime to) {
    switch (_view) {
      case CalendarView.day:
        return formatDate(_anchor);
      case CalendarView.week:
        final last = _addDays(to, -1);
        if (from.month == last.month) {
          return '${DateFormat.MMMd().format(from)} – ${last.day}, ${last.year}';
        }
        if (from.year == last.year) {
          return '${DateFormat.MMMd().format(from)} – ${DateFormat.MMMd().format(last)}, ${last.year}';
        }
        return '${DateFormat.yMMMd().format(from)} – ${DateFormat.yMMMd().format(last)}';
      case CalendarView.month:
        return DateFormat.yMMMM().format(_anchor);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (from, to) = _range();
    final sessions = ref.watch(sessionsBetweenProvider((from, to))).value ?? const [];
    // Refresh once a minute, and only when something on screen moves: a
    // running session grows and the current-time line advances.
    final wallClock = DateTime.now();
    final live =
        sessions.any((s) => s.endedAt == null) ||
        (!wallClock.isBefore(from) && wallClock.isBefore(to));
    final now = live ? (ref.watch(minuteClockProvider).value ?? wallClock) : wallClock;
    final tasks = {for (final t in ref.watch(tasksProvider).value ?? const <Task>[]) t.id: t};
    final entries = [
      for (final s in sessions) _Entry.tracked(s, tasks[s.taskId], now),
      if (_showPlanned)
        for (final t in tasks.values)
          if (t.plannedStart != null && _Entry.planned(t).overlaps(from, to)) _Entry.planned(t),
    ];
    final theme = Theme.of(context);

    Widget nav({required bool compact}) => Row(
      children: [
        OutlinedButton(
          onPressed: () => setState(() => _anchor = startOfDay(DateTime.now())),
          child: const Text('Today'),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Previous',
          onPressed: () => _shift(-1),
          icon: const Icon(Icons.chevron_left),
        ),
        IconButton(
          tooltip: 'Next',
          onPressed: () => _shift(1),
          icon: const Icon(Icons.chevron_right),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            _title(from, to),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge,
          ),
        ),
        if (compact)
          IconButton(
            tooltip: _showPlanned ? 'Hide planned tasks' : 'Show planned tasks',
            isSelected: _showPlanned,
            icon: const Icon(Icons.schedule_outlined),
            selectedIcon: const Icon(Icons.schedule),
            onPressed: () => setState(() => _showPlanned = !_showPlanned),
          )
        else
          Tooltip(
            message: 'Show planned tasks (outlined) next to tracked time',
            child: FilterChip(
              label: const Text('Planned'),
              avatar: const Icon(Icons.schedule, size: 18),
              showCheckmark: false,
              selected: _showPlanned,
              onSelected: (v) => setState(() => _showPlanned = v),
            ),
          ),
      ],
    );
    final picker = SegmentedButton<CalendarView>(
      segments: const [
        ButtonSegment(value: CalendarView.day, label: Text('Day')),
        ButtonSegment(value: CalendarView.week, label: Text('Week')),
        ButtonSegment(value: CalendarView.month, label: Text('Month')),
      ],
      selected: {_view},
      onSelectionChanged: (s) => setState(() => _view = s.first),
      showSelectedIcon: false,
      style: const ButtonStyle(visualDensity: VisualDensity.compact),
    );

    final body = switch (_view) {
      CalendarView.day => Column(
        children: [
          _DaySummary(totals: _dayTotals(entries, _anchor)),
          const Divider(height: 1),
          Expanded(
            child: _TimeGrid(
              key: const ValueKey('day'),
              days: [_anchor],
              entries: entries,
              now: now,
              showHeader: false,
            ),
          ),
        ],
      ),
      CalendarView.week => _TimeGrid(
        key: const ValueKey('week'),
        days: [for (var i = 0; i < 7; i++) _addDays(from, i)],
        entries: entries,
        now: now,
        onDayTap: _openDay,
      ),
      CalendarView.month => _MonthGrid(
        start: from,
        month: _anchor.month,
        entries: entries,
        now: now,
        onDayTap: _openDay,
      ),
    };

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: LayoutBuilder(
            builder: (context, c) {
              if (c.maxWidth < 560) {
                return Column(children: [nav(compact: true), const SizedBox(height: 8), picker]);
              }
              return Row(
                children: [
                  Expanded(child: nav(compact: false)),
                  const SizedBox(width: 12),
                  picker,
                ],
              );
            },
          ),
        ),
        const Divider(height: 1),
        Expanded(child: body),
      ],
    );
  }
}

/// Day view header: time per task for the day.
class _DaySummary extends StatelessWidget {
  const _DaySummary({required this.totals});

  final List<(Task?, int, Duration)> totals;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    if (totals.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text('No time tracked on this day.', style: muted),
        ),
      );
    }
    final total = totals.fold(Duration.zero, (s, t) => s + t.$3);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Total', style: theme.textTheme.labelMedium?.copyWith(color: muted.color)),
              Text(formatShort(total), style: theme.textTheme.titleLarge),
            ],
          ),
          const SizedBox(width: 24),
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (task, id, d) in totals)
                  Chip(
                    avatar: CircleAvatar(backgroundColor: taskColor(id), radius: 6),
                    label: Text('${task?.title ?? 'Deleted task'}  ${formatShort(d)}'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Hour-by-hour timeline for one or more days (Day and Week views).
class _TimeGrid extends StatefulWidget {
  const _TimeGrid({
    super.key,
    required this.days,
    required this.entries,
    required this.now,
    this.showHeader = true,
    this.onDayTap,
  });

  final List<DateTime> days;
  final List<_Entry> entries;
  final DateTime now;
  final bool showHeader;
  final void Function(DateTime day)? onDayTap;

  @override
  State<_TimeGrid> createState() => _TimeGridState();
}

class _TimeGridState extends State<_TimeGrid> {
  // Open near the current time, like a calendar app does.
  late final _scroll = ScrollController(
    initialScrollOffset: ((DateTime.now().hour - 2).clamp(0, 16)) * _hourHeight,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = startOfDay(widget.now);
    final hourStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return Column(
      children: [
        if (widget.showHeader)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                const SizedBox(width: _gutterWidth),
                for (final d in widget.days)
                  Expanded(
                    child: _DayHeader(
                      day: d,
                      isToday: d == today,
                      onTap: widget.onDayTap == null ? null : () => widget.onDayTap!(d),
                    ),
                  ),
              ],
            ),
          ),
        if (widget.showHeader) const Divider(height: 1),
        if (widget.entries.any((e) => e.allDay)) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: _gutterWidth,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4, right: 8),
                    child: Text('All day', textAlign: TextAlign.right, style: hourStyle),
                  ),
                ),
                for (final d in widget.days)
                  Expanded(
                    child: Column(
                      children: [
                        for (final e in widget.entries)
                          if (e.allDay && e.clipTo(d) != null) _AllDayChip(entry: e),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
        ],
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            child: SizedBox(
              height: 24 * _hourHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: _gutterWidth,
                    child: Stack(
                      children: [
                        for (var h = 1; h < 24; h++)
                          Positioned(
                            top: h * _hourHeight - 7,
                            right: 8,
                            child: Text(
                              DateFormat.j().format(DateTime(2000, 1, 1, h)),
                              style: hourStyle,
                            ),
                          ),
                      ],
                    ),
                  ),
                  for (final d in widget.days)
                    Expanded(
                      child: _DayColumn(
                        day: d,
                        entries: [
                          for (final e in widget.entries)
                            if (!e.allDay) ?e.clipTo(d),
                        ],
                        now: d == today ? widget.now : null,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.day, required this.isToday, this.onTap});

  final DateTime day;
  final bool isToday;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Column(
        children: [
          Text(
            DateFormat.E().format(day).toUpperCase(),
            style: theme.textTheme.labelSmall?.copyWith(
              color: isToday ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isToday ? scheme.primary : null,
            ),
            child: Text(
              '${day.day}',
              style: theme.textTheme.titleMedium?.copyWith(
                color: isToday ? scheme.onPrimary : scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One day's column: hour lines, session blocks and the current-time line.
class _DayColumn extends StatelessWidget {
  const _DayColumn({required this.day, required this.entries, required this.now});

  final DateTime day;
  final List<_Entry> entries;
  final DateTime? now;

  double _y(DateTime t) => t.difference(day).inSeconds / 3600 * _hourHeight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lineColor = scheme.outlineVariant.withValues(alpha: 0.5);
    final placed = _layout(entries);
    final n = now;

    return LayoutBuilder(
      builder: (context, c) {
        final width = c.maxWidth - 4;
        return Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: lineColor)),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (var h = 1; h < 24; h++)
                Positioned(
                  top: h * _hourHeight,
                  left: 0,
                  right: 0,
                  child: Divider(height: 1, color: lineColor),
                ),
              for (final p in placed)
                Positioned(
                  top: _y(p.entry.start),
                  height: (_y(p.entry.end) - _y(p.entry.start)).clamp(
                    _minBlockHeight,
                    double.infinity,
                  ),
                  left: 2 + width * p.column / p.columns,
                  width: width / p.columns - 2,
                  child: p.entry.planned
                      ? _PlannedBlock(entry: p.entry, now: n ?? DateTime.now())
                      : _SessionBlock(entry: p.entry),
                ),
              if (n != null)
                Positioned(
                  top: _y(n) - 5,
                  left: -5,
                  right: 0,
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: scheme.error, shape: BoxShape.circle),
                      ),
                      Expanded(child: Container(height: 2, color: scheme.error)),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Placed {
  _Placed(this.entry, this.column);

  final _Entry entry;
  final int column;
  int columns = 1;
}

/// Puts overlapping blocks side by side, like a calendar app.
List<_Placed> _layout(List<_Entry> entries) {
  // Very short sessions are drawn taller than they are, so lay out by
  // their drawn size to stop them hiding each other.
  const minVisual = Duration(seconds: (_minBlockHeight / _hourHeight * 3600) ~/ 1);
  DateTime visualEnd(_Entry e) => e.duration < minVisual ? e.start.add(minVisual) : e.end;

  final sorted = [...entries]..sort((a, b) => a.start.compareTo(b.start));
  final result = <_Placed>[];
  var cluster = <_Placed>[];
  var columnEnds = <DateTime>[];
  DateTime? clusterEnd;

  void flush() {
    for (final p in cluster) {
      p.columns = columnEnds.length;
    }
    result.addAll(cluster);
    cluster = [];
    columnEnds = [];
    clusterEnd = null;
  }

  for (final e in sorted) {
    final end = visualEnd(e);
    if (clusterEnd != null && !e.start.isBefore(clusterEnd!)) flush();
    var col = columnEnds.indexWhere((c) => !e.start.isBefore(c));
    if (col == -1) {
      col = columnEnds.length;
      columnEnds.add(end);
    } else {
      columnEnds[col] = end;
    }
    cluster.add(_Placed(e, col));
    if (clusterEnd == null || end.isAfter(clusterEnd!)) clusterEnd = end;
  }
  flush();
  return result;
}

class _SessionBlock extends StatelessWidget {
  const _SessionBlock({required this.entry});

  final _Entry entry;

  @override
  Widget build(BuildContext context) {
    final color = entry.color;
    final on = _onColor(color);
    final s = entry.session!;
    final range =
        '${formatTime(s.startedAt)} – ${s.endedAt == null ? 'now' : formatTime(s.endedAt!)}';
    final reason = s.pauseReason;
    final tooltip = [
      entry.title,
      '$range  (${formatShort((s.endedAt ?? entry.end).difference(s.startedAt))})',
      if (reason != null) 'Paused: $reason',
    ].join('\n');

    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openSession(context, s),
          child: Container(
            decoration: entry.running
                ? BoxDecoration(
                    border: Border.all(color: on.withValues(alpha: 0.6), width: 1.5),
                    borderRadius: BorderRadius.circular(6),
                  )
                : null,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: LayoutBuilder(
              builder: (context, c) {
                // Week view on a phone: columns are too narrow for text.
                if (c.maxWidth < 24) return const SizedBox.shrink();
                final small = Theme.of(context).textTheme.labelSmall?.copyWith(color: on);
                final bold = small?.copyWith(fontWeight: FontWeight.w600);
                if (c.maxHeight < 34) {
                  return Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: bold,
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: bold),
                    Text(range, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                    if (reason != null && c.maxHeight >= 50)
                      Text(
                        'Paused: $reason',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small,
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// A planned task: outlined in the task's colour so it reads as "intended",
/// not "done". Clicking opens the task.
class _PlannedBlock extends ConsumerWidget {
  const _PlannedBlock({required this.entry, required this.now});

  final _Entry entry;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final color = entry.color;
    final t = entry.task!;
    final done = t.status == TaskStatus.done;
    // Planned end (or start, if there's no end) has passed and it's not done.
    final overdue = !done && (t.plannedEnd ?? t.plannedStart!).isBefore(now);
    final range = t.plannedEnd == null
        ? 'Planned ${formatTime(t.plannedStart!)}'
        : 'Planned ${formatTime(t.plannedStart!)} – ${formatTime(t.plannedEnd!)}';
    final status = done ? 'Done' : (overdue ? 'Not done yet' : null);
    final textColor = theme.colorScheme.onSurface;

    return Opacity(
      opacity: done ? 0.55 : 1,
      child: Tooltip(
        message: [entry.title, range, ?status].join('\n'),
        waitDuration: const Duration(milliseconds: 400),
        child: Material(
          color: color.withValues(alpha: 0.14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: overdue ? theme.colorScheme.error : color, width: 1.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => ref.read(selectedTaskProvider.notifier).select(t.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: LayoutBuilder(
                builder: (context, c) {
                  if (c.maxWidth < 14) return const SizedBox.shrink();
                  final small = theme.textTheme.labelSmall?.copyWith(color: textColor);
                  final bold = small?.copyWith(
                    fontWeight: FontWeight.w600,
                    decoration: done ? TextDecoration.lineThrough : null,
                  );
                  final icon = Icon(
                    done ? Icons.check_circle_outline : Icons.schedule,
                    size: 12,
                    color: overdue ? theme.colorScheme.error : color,
                  );
                  if (c.maxWidth < 40) return Align(alignment: Alignment.topLeft, child: icon);
                  final title = Row(
                    children: [
                      icon,
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: bold,
                        ),
                      ),
                    ],
                  );
                  if (c.maxHeight < 34) return title;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      Text(range, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                      if (status != null && c.maxHeight >= 50)
                        Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: small?.copyWith(color: overdue ? theme.colorScheme.error : null),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An all-day planned task in the row above the hour grid.
class _AllDayChip extends ConsumerWidget {
  const _AllDayChip({required this.entry});

  final _Entry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final done = entry.task?.status == TaskStatus.done;
    return Opacity(
      opacity: done ? 0.55 : 1,
      child: Tooltip(
        message: '${entry.title}\nPlanned (all day)${done ? '\nDone' : ''}',
        child: Material(
          color: entry.color.withValues(alpha: 0.14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(color: entry.color),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => ref.read(selectedTaskProvider.notifier).select(entry.taskId),
            child: Container(
              height: 20,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.centerLeft,
              child: Text(
                entry.title,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: theme.textTheme.labelSmall?.copyWith(
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Six-week month grid with time per task in each day.
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.start,
    required this.month,
    required this.entries,
    required this.now,
    required this.onDayTap,
  });

  final DateTime start;
  final int month;
  final List<_Entry> entries;
  final DateTime now;
  final void Function(DateTime day) onDayTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = startOfDay(now);
    final lineColor = scheme.outlineVariant.withValues(alpha: 0.5);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Text(
                    DateFormat.E().format(_addDays(start, i)).toUpperCase(),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        ),
        for (var w = 0; w < 6; w++)
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: _MonthCell(
                      day: _addDays(start, w * 7 + i),
                      inMonth: _addDays(start, w * 7 + i).month == month,
                      isToday: _addDays(start, w * 7 + i) == today,
                      totals: _dayTotals(entries, _addDays(start, w * 7 + i)),
                      planned: _plannedOn(entries, _addDays(start, w * 7 + i)),
                      lineColor: lineColor,
                      onTap: () => onDayTap(_addDays(start, w * 7 + i)),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _MonthCell extends StatelessWidget {
  const _MonthCell({
    required this.day,
    required this.inMonth,
    required this.isToday,
    required this.totals,
    required this.planned,
    required this.lineColor,
    required this.onTap,
  });

  final DateTime day;
  final bool inMonth;
  final bool isToday;
  final List<(Task?, int, Duration)> totals;
  final List<_Entry> planned;
  final Color lineColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dim = !inMonth;

    return InkWell(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: lineColor),
            left: BorderSide(color: lineColor),
          ),
        ),
        padding: const EdgeInsets.all(4),
        child: LayoutBuilder(
          builder: (context, c) {
            // Tracked totals first, then planned tasks, as many as fit.
            // Phone cells are ~55px wide: show just the time spent / start time.
            final narrow = c.maxWidth < 90;
            final rows = <Widget>[
              for (final (task, id, d) in totals) _trackedRow(theme, task, id, d, dim, narrow),
              for (final e in planned) _plannedRow(theme, e, dim, narrow),
            ];
            final fit = ((c.maxHeight - 26) / (rowHeight + 2)).floor().clamp(0, 99);
            final shown = rows.length > fit ? (fit - 1).clamp(0, 99) : rows.length;
            final hidden = rows.length - shown;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isToday ? scheme.primary : null,
                    ),
                    child: Text(
                      '${day.day}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: isToday
                            ? scheme.onPrimary
                            : dim
                            ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
                            : scheme.onSurface,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                ...rows.take(shown),
                if (hidden > 0)
                  Text(
                    '+$hidden more',
                    style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  static const rowHeight = 18.0;

  /// Filled chip: time tracked on this task that day.
  Widget _trackedRow(ThemeData theme, Task? task, int id, Duration d, bool dim, bool narrow) {
    final on = _onColor(taskColor(id));
    return Container(
      height: rowHeight,
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: taskColor(id).withValues(alpha: dim ? 0.5 : 1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: narrow
          ? Text(
              formatShort(d),
              maxLines: 1,
              overflow: TextOverflow.clip,
              style: theme.textTheme.labelSmall?.copyWith(color: on, fontWeight: FontWeight.w600),
            )
          : Row(
              children: [
                Expanded(
                  child: Text(
                    task?.title ?? 'Task',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: on),
                  ),
                ),
                Text(
                  formatShort(d),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: on,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
    );
  }

  /// Outlined chip: a task planned to start that day.
  Widget _plannedRow(ThemeData theme, _Entry e, bool dim, bool narrow) {
    final done = e.task?.status == TaskStatus.done;
    return Opacity(
      opacity: dim || done ? 0.55 : 1,
      child: Container(
        height: rowHeight,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: e.color.withValues(alpha: 0.14),
          border: Border.all(color: e.color),
          borderRadius: BorderRadius.circular(4),
        ),
        child: e.allDay
            ? Text(
                e.title,
                maxLines: 1,
                overflow: narrow ? TextOverflow.clip : TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              )
            : narrow
            ? Text(
                DateFormat('h:mm').format(e.start),
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
              )
            : Row(
                children: [
                  Text(
                    DateFormat.jm().format(e.start),
                    style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      e.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        decoration: done ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
