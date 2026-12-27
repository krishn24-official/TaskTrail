import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/navigation.dart';
import '../../core/widgets.dart';
import '../../core/shortcuts.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../sessions/pause_dialog.dart';
import 'finish_dialog.dart';
import 'task_detail.dart';
import 'task_form.dart';

/// Two panes on wide screens; list → detail navigation on narrow ones.
///
/// Opening a task always goes through [selectedTaskProvider], wherever it
/// comes from (this list, a reminder, the running bar, the calendar, a
/// note), and this page shows it: in the detail pane, or on narrow screens
/// as a page on top.
class TasksPage extends ConsumerStatefulWidget {
  const TasksPage({super.key});

  @override
  ConsumerState<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends ConsumerState<TasksPage> {
  /// From the last layout; decides whether a selection opens a page.
  bool _wide = true;

  @override
  void initState() {
    super.initState();
    ref.listenManual(selectedTaskProvider, (_, id) {
      if (id == null || !mounted) return;
      revealSelection(
        context,
        push: !_wide,
        page: (_) => Scaffold(appBar: AppBar(), body: TaskDetail(taskId: id)),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final wide = _wide = c.maxWidth >= 760;
      final selected = ref.watch(selectedTaskProvider);
      final list = TaskListPane(
        onOpen: (id) => ref.read(selectedTaskProvider.notifier).select(id),
      );
      if (!wide) return list;
      return Row(
        children: [
          SizedBox(width: 360, child: list),
          const VerticalDivider(width: 1),
          Expanded(
            child: selected == null
                ? const _EmptyDetail()
                : TaskDetail(key: ValueKey(selected), taskId: selected),
          ),
        ],
      );
    });
  }
}

class _EmptyDetail extends StatelessWidget {
  const _EmptyDetail();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_outlined, size: 48, color: color),
          const SizedBox(height: 12),
          Text('Select a task to see its timer and history',
              style: TextStyle(color: color)),
        ],
      ),
    );
  }
}

class TaskListPane extends ConsumerStatefulWidget {
  const TaskListPane({super.key, required this.onOpen});

  final void Function(int taskId) onOpen;

  @override
  ConsumerState<TaskListPane> createState() => _TaskListPaneState();
}

class _TaskListPaneState extends ConsumerState<TaskListPane> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _showDone = false;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Opens the new-task dialog (title prefilled from the box) to ask for
  /// the start time, expected end and reminders.
  Future<void> _add() async {
    final id = await showNewTaskDialog(context, title: _input.text.trim());
    if (id == null || !mounted) return;
    _input.clear();
    setState(() => _showDone = false);
    // Focus first: on narrow screens selecting opens the task on top, and
    // focus must not land back in this box behind it.
    _focus.requestFocus();
    ref.read(selectedTaskProvider.notifier).select(id);
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(tasksProvider);
    final totals = ref.watch(taskTotalsProvider).value ?? const {};
    final running = ref.watch(runningSessionProvider).value;
    final selected = ref.watch(selectedTaskProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _input,
            focusNode: _focus,
            decoration: InputDecoration(
              hintText: 'Add a task',
              prefixIcon: const Icon(Icons.add),
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: IconButton(
                  tooltip: 'Add', icon: const Icon(Icons.keyboard_return), onPressed: _add),
            ),
            onSubmitted: (_) => _add(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('To do')),
              ButtonSegment(value: true, label: Text('Done')),
            ],
            selected: {_showDone},
            onSelectionChanged: (s) => setState(() => _showDone = s.first),
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: tasks.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Could not load tasks: ${describeError(e)}')),
            data: (all) {
              final visible = all
                  .where((t) => (t.status == TaskStatus.done) == _showDone)
                  .toList();
              if (visible.isEmpty) {
                return Center(
                  child: Text(_showDone ? 'No completed tasks yet' : 'No tasks yet — add one above',
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                );
              }
              return ListView.builder(
                itemCount: visible.length,
                itemBuilder: (context, i) {
                  final t = visible[i];
                  final isRunning = running?.taskId == t.id;
                  return _TaskTile(
                    task: t,
                    total: totals[t.id] ?? Duration.zero,
                    running: isRunning ? running : null,
                    selected: selected == t.id,
                    onTap: () => widget.onOpen(t.id),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TaskTile extends ConsumerWidget {
  String _subtitle() {
    final parts = [total == Duration.zero ? 'Not started' : formatShort(total)];
    final start = task.plannedStart;
    final done = task.completedAt;
    if (done != null) {
      parts.add('Finished ${formatWhen(done)}');
    } else if (start != null) {
      parts.add(task.plannedAllDay ? 'Planned ${formatDay(start)}' : 'Starts ${formatWhen(start)}');
    }
    return parts.join(' · ');
  }

  const _TaskTile({
    required this.task,
    required this.total,
    required this.running,
    required this.selected,
    required this.onTap,
  });

  final Task task;
  final Duration total;
  final Session? running;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.read(databaseProvider);
    final done = task.status == TaskStatus.done;
    final scheme = Theme.of(context).colorScheme;
    final r = running;

    return ListTile(
      selected: selected,
      selectedTileColor: scheme.secondaryContainer.withValues(alpha: 0.5),
      onTap: onTap,
      leading: Checkbox(
        value: done,
        onChanged: (v) => v == true
            ? markTaskDone(context, ref, task)
            : db.setTaskDone(task.id, false),
      ),
      title: Text(
        task.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: done ? const TextStyle(decoration: TextDecoration.lineThrough) : null,
      ),
      subtitle: r != null
          ? ElapsedText(r.startedAt,
              base: total, style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600))
          : Text(_subtitle()),
      trailing: done
          ? null
          : IconButton(
              tooltip: timerTooltip(running: r != null),
              icon: Icon(r != null ? Icons.pause_circle : Icons.play_circle_outline,
                  color: r != null ? scheme.error : scheme.primary),
              onPressed: () =>
                  r != null ? pauseSession(context, ref, r) : db.startSession(task.id),
            ),
    );
  }
}
