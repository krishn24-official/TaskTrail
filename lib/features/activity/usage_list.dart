import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import 'activity_probe.dart';
import 'usage_summary.dart';

/// Apps ranked by time, each expandable to show window titles.
class UsageList extends StatelessWidget {
  const UsageList({super.key, required this.summaries, this.emptyText});

  final List<AppUsageSummary> summaries;
  final String? emptyText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (summaries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(emptyText ?? 'No app activity recorded.',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      );
    }
    final max = summaries.first.total.inSeconds.clamp(1, 1 << 31);
    return Column(
      children: [
        for (final s in summaries)
          ExpansionTile(
            shape: const Border(),
            title: Row(
              children: [
                Expanded(child: Text(prettyAppName(s.appName))),
                Text(formatShort(s.total),
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: s.total.inSeconds / max,
                  minHeight: 6,
                ),
              ),
            ),
            children: [
              for (final t in s.sortedTitles.take(15))
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.only(left: 32, right: 16),
                  title: Text(t.key, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Text(formatShort(t.value)),
                ),
            ],
          ),
      ],
    );
  }
}
