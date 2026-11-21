import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../activity/usage_list.dart';
import '../activity/usage_summary.dart';
import '../tasks/task_detail.dart';

/// Summary of one session: what you wrote and which apps you used.
class SessionPage extends ConsumerWidget {
  const SessionPage({super.key, required this.sessionId});

  final int sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider(sessionId)).value;
    if (session == null) {
      return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
    }
    final task = ref.watch(taskProvider(session.taskId)).value;
    final notes = ref.watch(notesProvider(sessionId)).value ?? const [];
    final end = session.endedAt ?? DateTime.now();
    final segments = ref
            .watch(usageBetweenProvider((session.startedAt, session.endedAt ?? DateTime(9999))))
            .value ??
        const [];
    final usage = summarizeUsage(segments, session.startedAt, end);
    final tracked = usage.fold(Duration.zero, (sum, u) => sum + u.total);
    final duration = end.difference(session.startedAt);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(task?.title ?? 'Session'),
        actions: [
          IconButton(
            tooltip: 'Delete session',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final ok = await confirmDelete(context,
                  title: 'Delete session?',
                  message: 'This session and its notes will be permanently deleted.');
              if (ok && context.mounted) {
                Navigator.pop(context);
                await ref.read(databaseProvider).deleteSession(sessionId);
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Card.filled(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Wrap(
                  spacing: 40,
                  runSpacing: 16,
                  children: [
                    StatTile('Date', formatDate(session.startedAt)),
                    StatTile('Time',
                        '${formatTime(session.startedAt)} – ${session.endedAt == null ? 'now' : formatTime(end)}'),
                    StatTile('Duration', formatClock(duration)),
                    StatTile('Active on computer', formatShort(tracked)),
                    if (session.pauseReason != null)
                      StatTile('Pause reason', session.pauseReason!),
                  ],
                ),
              ),
            ),
          ),
          SectionHeader('Notes (${notes.length})'),
          if (notes.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('No notes were added in this session.',
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
            ),
          for (final n in notes) NoteTile(note: n, sessionStart: session.startedAt),
          const SectionHeader('Apps used'),
          UsageList(
            summaries: usage,
            emptyText: 'No app activity was recorded during this session.',
          ),
        ],
      ),
    );
  }
}
