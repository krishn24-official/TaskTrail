import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/widgets.dart';
import '../../core/shortcuts.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../../core/links.dart';
import '../notes/notes_page.dart';
import '../reminders/reminders.dart';
import '../sessions/pause_dialog.dart';
import 'finish_dialog.dart';
import 'task_form.dart';
import '../sessions/session_page.dart';

class TaskDetail extends ConsumerWidget {
  const TaskDetail({super.key, required this.taskId});

  final int taskId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = ref.watch(taskProvider(taskId)).value;
    if (task == null) return const SizedBox.shrink();

    final running = ref.watch(runningSessionProvider).value;
    final mine = running?.taskId == taskId ? running : null;
    final sessions = ref.watch(sessionsForTaskProvider(taskId)).value ?? const [];
    // Only rebuild when this task's total changes, not any task's.
    final total =
        ref.watch(taskTotalsProvider.select((t) => t.value?[taskId])) ?? Duration.zero;
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 8, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(task.title, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 4),
                    _CreatedLine(task: task),
                    if (task.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      LinkifiedText(task.description,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    ],
                  ],
                ),
              ),
              _TaskMenu(task: task),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: _TimerCard(task: task, running: mine, total: total),
        ),
        if (mine != null) _LiveNotes(session: mine),
        _LinkedNotes(taskId: taskId),
        SectionHeader('Sessions (${sessions.where((s) => s.endedAt != null).length})'),
        if (sessions.every((s) => s.endedAt == null))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('Finished sessions will appear here.',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
          ),
        for (final s in sessions.where((s) => s.endedAt != null))
          _SessionTile(session: s),
      ],
    );
  }
}

/// "Created Fri, Nov 20, 2026 at 6:35 PM", plus completion time if done.
/// Each part wraps its text on narrow screens instead of overflowing.
class _CreatedLine extends ConsumerWidget {
  const _CreatedLine({required this.task});

  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final done = task.completedAt;
    final start = task.plannedStart;
    return Wrap(
      spacing: 16,
      runSpacing: 2,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.event_outlined, size: 14, color: style?.color),
          const SizedBox(width: 4),
          Flexible(
            child: Text('Created ${formatDate(task.createdAt)} at ${formatTime(task.createdAt)}',
                style: style),
          ),
        ]),
        if (start != null)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.schedule, size: 14, color: style?.color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(plannedLabel(task), style: style),
            ),
          ]),
        if (hasReminder(task) && done == null)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.notifications_outlined, size: 14, color: style?.color),
            const SizedBox(width: 4),
            Flexible(
              child: Text('Reminder: ${describeTaskReminder(task)}', style: style),
            ),
          ]),
        if (done != null)
          InkWell(
            onTap: () => markTaskDone(context, ref, task),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.check_circle_outline, size: 14, color: style?.color),
              const SizedBox(width: 4),
              Flexible(
                  child: Text('Completed ${formatDate(done)} at ${formatTime(done)}', style: style)),
              const SizedBox(width: 4),
              Icon(Icons.edit, size: 12, color: style?.color),
            ]),
          ),
      ],
    );
  }
}

class _TaskMenu extends ConsumerWidget {
  const _TaskMenu({required this.task});

  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.read(databaseProvider);
    return PopupMenuButton<String>(
      onSelected: (v) async {
        switch (v) {
          case 'edit':
            await showEditTaskDialog(context, task);
          case 'finish':
            await markTaskDone(context, ref, task);
          case 'delete':
            final ok = await confirmDelete(context,
                title: 'Delete task?',
                message: '"${task.title}" and all its sessions and session notes will be '
                    'permanently deleted. Notes linked from the Notes tab are kept.');
            if (ok) {
              ref.read(selectedTaskProvider.notifier).select(null);
              await db.deleteTask(task.id);
              if (context.mounted && Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              }
            }
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'edit', child: Text('Edit task & reminders')),
        PopupMenuItem(
            value: 'finish',
            child: Text(task.completedAt == null ? 'Mark done…' : 'Change finish time')),
        const PopupMenuItem(value: 'delete', child: Text('Delete')),
      ],
    );
  }
}

class _TimerCard extends ConsumerWidget {
  const _TimerCard({required this.task, required this.running, required this.total});

  final Task task;
  final Session? running;
  final Duration total;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.read(databaseProvider);
    final theme = Theme.of(context);
    final r = running;
    final done = task.status == TaskStatus.done;
    final big = theme.textTheme.displayMedium?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w300,
    );

    return Card.filled(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r != null ? 'This session' : 'Total time',
                      style: theme.textTheme.labelLarge),
                  const SizedBox(height: 4),
                  if (r != null)
                    ElapsedText(r.startedAt, style: big)
                  else
                    Text(formatClock(total), style: big),
                  const SizedBox(height: 4),
                  if (r != null)
                    ElapsedText(r.startedAt,
                        base: total,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: theme.colorScheme.onSurfaceVariant))
                  else
                    Text(done ? 'Completed' : 'Not running',
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
            if (!done)
              Tooltip(
                message: timerTooltip(running: r != null),
                child: r != null
                    ? FilledButton.icon(
                        style: FilledButton.styleFrom(
                            backgroundColor: theme.colorScheme.error,
                            foregroundColor: theme.colorScheme.onError,
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18)),
                        onPressed: () => pauseSession(context, ref, r),
                        icon: const Icon(Icons.pause),
                        label: const Text('Pause'),
                      )
                    : FilledButton.icon(
                        style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18)),
                        onPressed: () => db.startSession(task.id),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(total == Duration.zero ? 'Start' : 'Resume'),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Note input + notes for the running session.
class _LiveNotes extends ConsumerStatefulWidget {
  const _LiveNotes({required this.session});

  final Session session;

  @override
  ConsumerState<_LiveNotes> createState() => _LiveNotesState();
}

class _LiveNotesState extends ConsumerState<_LiveNotes> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    await ref.read(databaseProvider).addNote(widget.session.id, text);
  }

  @override
  Widget build(BuildContext context) {
    final notes = ref.watch(notesProvider(widget.session.id)).value ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Notes for this session'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: _input,
            // Desktop only: on a phone this would pop up the keyboard every
            // time a running task is opened.
            autofocus: const {TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS}
                .contains(Theme.of(context).platform),
            decoration: InputDecoration(
              hintText: 'What are you doing right now?',
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: IconButton(
                  tooltip: 'Add note', icon: const Icon(Icons.send), onPressed: _add),
            ),
            onSubmitted: (_) => _add(),
          ),
        ),
        const SizedBox(height: 4),
        for (final n in notes.reversed)
          NoteTile(note: n, sessionStart: widget.session.startedAt),
      ],
    );
  }
}

/// A note with its clock time and offset into the session.
class NoteTile extends ConsumerWidget {
  const NoteTile({super.key, required this.note, required this.sessionStart});

  final SessionNote note;
  final DateTime sessionStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return ListTile(
      dense: true,
      leading: SizedBox(
        width: 72,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(formatTime(note.createdAt), style: theme.textTheme.labelMedium),
            Text('+${formatClock(note.createdAt.difference(sessionStart))}',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
      title: LinkifiedText(note.body),
      trailing: IconButton(
        tooltip: 'Delete note',
        icon: const Icon(Icons.close, size: 18),
        onPressed: () => ref.read(databaseProvider).deleteNote(note.id),
      ),
    );
  }
}

/// Notes from the Notes tab that are linked to this task.
class _LinkedNotes extends ConsumerWidget {
  const _LinkedNotes({required this.taskId});

  final int taskId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notes = ref.watch(userNotesForTaskProvider(taskId)).value ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          'Notes (${notes.length})',
          trailing: TextButton.icon(
            onPressed: () => createNote(ref, NoteKind.text, taskId: taskId),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add note'),
          ),
        ),
        for (final n in notes)
          NoteListTile(
            note: n,
            onTap: () => ref.read(selectedNoteProvider.notifier).select(n.id),
          ),
      ],
    );
  }
}

class _SessionTile extends StatelessWidget {
  const _SessionTile({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final end = session.endedAt!;
    return ListTile(
      leading: const Icon(Icons.history),
      title: Text(formatDate(session.startedAt)),
      subtitle: Text([
        '${formatTime(session.startedAt)} – ${formatTime(end)}',
        if (session.pauseReason != null) 'Paused: ${session.pauseReason}',
      ].join('  ·  ')),
      trailing: Text(formatShort(end.difference(session.startedAt)),
          style: Theme.of(context).textTheme.titleSmall),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => SessionPage(sessionId: session.id))),
    );
  }
}
