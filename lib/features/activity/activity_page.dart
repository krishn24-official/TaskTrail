import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import 'activity_providers.dart';
import 'usage_list.dart';
import 'usage_summary.dart';

/// App usage for one day, whether or not a timer was running.
class ActivityPage extends ConsumerStatefulWidget {
  const ActivityPage({super.key});

  @override
  ConsumerState<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends ConsumerState<ActivityPage> {
  DateTime _day = startOfDay(DateTime.now());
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

  /// If the user is looking at today when the date changes, move to the
  /// new day instead of quietly showing yesterday.
  void _scheduleMidnight() {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(next.difference(now) + const Duration(seconds: 1), () {
      final yesterday = DateTime(next.year, next.month, next.day - 1);
      if (mounted && _day == yesterday) setState(() => _day = next);
      _scheduleMidnight();
    });
  }

  void _shift(int days) =>
      setState(() => _day = DateTime(_day.year, _day.month, _day.day + days));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dayEnd = DateTime(_day.year, _day.month, _day.day + 1);
    final now = DateTime.now();
    final isToday = _day == startOfDay(now);
    // No clock here: the recorder saves the current app every 15 seconds,
    // and each save already refreshes this page.
    final segments = ref.watch(usageBetweenProvider((_day, dayEnd))).value ?? const [];
    final daily = ref.watch(dailyUsageBetweenProvider((_day, dayEnd))).value ?? const [];
    final usage = addDailyTotals(summarizeUsage(segments, _day, isToday ? now : dayEnd), daily);
    final total = usage.fold(Duration.zero, (sum, u) => sum + u.total);
    final supported = ref.watch(trackingSupportedProvider);
    final enabled = ref.watch(trackingEnabledProvider).value ?? false;
    // Android: usage can only be read once the user allows Usage access.
    final needsAccess =
        Platform.isAndroid && enabled && ref.watch(usageAccessProvider).value == false;

    final list = ListView(
      padding: const EdgeInsets.only(bottom: 32),
      // Pull-to-refresh needs the list to be scrollable even when short.
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            children: [
              IconButton(
                  tooltip: 'Previous day',
                  onPressed: () => _shift(-1),
                  icon: const Icon(Icons.chevron_left)),
              Expanded(
                child: Text(isToday ? 'Today' : formatDate(_day),
                    textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
              ),
              IconButton(
                  tooltip: 'Next day',
                  onPressed: isToday ? null : () => _shift(1),
                  icon: const Icon(Icons.chevron_right)),
            ],
          ),
        ),
        Card.outlined(
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: SwitchListTile(
            title: const Text('Record app activity'),
            subtitle: Text(!supported
                ? 'Not supported on this platform yet.'
                : Platform.isAndroid
                    ? "Saved only on this phone. Uses Android's own usage record: app names "
                        'only, time with the screen off is skipped.'
                    : 'Saved only on this device. Idle time (2+ min without input) is skipped.'),
            value: supported && enabled,
            onChanged: supported
                ? (v) => ref.read(trackingEnabledProvider.notifier).set(v)
                : null,
          ),
        ),
        if (needsAccess)
          Card.filled(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Allow usage access', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  const Text(
                      'To show time per app, Android needs your permission. The button opens '
                      "TaskTrail's switch in Settings → Usage access: turn on 'Permit usage "
                      "access', then come back. The data is read and kept on this phone only."),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => ref.read(androidUsageProvider).openSettings(),
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Open Usage access settings'),
                  ),
                ],
              ),
            ),
          ),
        SectionHeader('Active time', trailing: Text(formatShort(total),
            style: theme.textTheme.titleMedium)),
        UsageList(
          summaries: usage,
          emptyText: Platform.isAndroid && !needsAccess && enabled
              ? 'No activity recorded for this day. Pull down to refresh.'
              : 'No activity recorded for this day.',
        ),
      ],
    );
    if (!Platform.isAndroid) return list;
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(usageAccessProvider);
        await ref.read(androidUsageImporterProvider)?.importNow();
      },
      child: list,
    );
  }
}
