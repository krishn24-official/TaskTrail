import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/app_log.dart';
import 'core/widgets.dart';
import 'data/database.dart';
import 'data/providers.dart';
import 'features/activity/activity_page.dart';
import 'features/activity/activity_providers.dart';
import 'features/calendar/calendar_page.dart';
import 'features/data/data_page.dart';
import 'features/notes/notes_page.dart';
import 'features/notes/vault.dart';
import 'features/reminders/reminder_providers.dart';
import 'features/sessions/pause_dialog.dart';
import 'features/tasks/task_form.dart';
import 'features/tray/tray_controller.dart';
import 'features/tasks/tasks_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLog.init();
  runApp(const ProviderScope(child: TaskTrailApp()));
}

/// Ctrl on Windows/Linux, Cmd on macOS.
SingleActivator _shortcut(LogicalKeyboardKey key, {bool shift = false}) => Platform.isMacOS
    ? SingleActivator(key, meta: true, shift: shift)
    : SingleActivator(key, control: true, shift: shift);

final _mod = Platform.isMacOS ? 'Cmd' : 'Ctrl';

class TaskTrailApp extends StatelessWidget {
  const TaskTrailApp({super.key});

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E7D6B), brightness: b),
          visualDensity: VisualDensity.standard,
        );
    return MaterialApp(
      title: 'TaskTrail',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _tab = 0;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Lock password notes when the app is minimised or sent to the background.
    _lifecycle = AppLifecycleListener(onHide: () => ref.read(vaultProvider.notifier).lock());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  static const _dataTab = 4;

  /// First time the close button is used: tray or quit?
  Future<(CloseAction, bool)?> _askCloseAction() async {
    var remember = true;
    return showDialog<(CloseAction, bool)>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialogState) => AlertDialog(
          title: const Text('Keep TaskTrail running?'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                    'In the tray, TaskTrail keeps tracking app activity and showing reminders. '
                    'Click the tray icon to open it again, or right-click it to quit.'),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: remember,
                  onChanged: (v) => setDialogState(() => remember = v ?? true),
                  title: const Text("Remember my choice (change it in the Data tab)"),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(c, (CloseAction.quit, remember)),
                child: const Text('Quit')),
            FilledButton(
                onPressed: () => Navigator.pop(c, (CloseAction.tray, remember)),
                child: const Text('Keep running in tray')),
          ],
        ),
      ),
    );
  }

  Future<void> _newTask() async {
    _selectTab(0);
    final id = await showNewTaskDialog(context);
    if (id != null) ref.read(selectedTaskProvider.notifier).select(id);
  }

  void _showShortcuts() => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Keyboard shortcuts'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (keys, action) in [
                  ('$_mod+N', 'New task'),
                  ('$_mod+Shift+N', 'New note'),
                  ('$_mod+1 … $_mod+5', 'Switch tab'),
                  ('$_mod+/', 'Show this list'),
                ])
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(action),
                    trailing: Text(keys, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
        ),
      );

  Map<ShortcutActivator, VoidCallback> get _shortcuts => {
        _shortcut(LogicalKeyboardKey.keyN): _newTask,
        _shortcut(LogicalKeyboardKey.keyN, shift: true): () => createNote(ref, NoteKind.text),
        _shortcut(LogicalKeyboardKey.slash): _showShortcuts,
        for (final (i, key) in [
          LogicalKeyboardKey.digit1,
          LogicalKeyboardKey.digit2,
          LogicalKeyboardKey.digit3,
          LogicalKeyboardKey.digit4,
          LogicalKeyboardKey.digit5,
        ].indexed)
          _shortcut(key): () => _selectTab(i),
      };

  void _selectTab(int i) {
    // Storage figures are read on demand, so refresh them on arrival.
    if (i == _dataTab) ref.invalidate(storageStatsProvider);
    setState(() => _tab = i);
  }

  static const _destinations = [
    (icon: Icons.checklist_outlined, selected: Icons.checklist, label: 'Tasks'),
    (icon: Icons.sticky_note_2_outlined, selected: Icons.sticky_note_2, label: 'Notes'),
    (icon: Icons.calendar_month_outlined, selected: Icons.calendar_month, label: 'Calendar'),
    (icon: Icons.insights_outlined, selected: Icons.insights, label: 'Activity'),
    (icon: Icons.storage_outlined, selected: Icons.storage, label: 'Data'),
  ];

  @override
  Widget build(BuildContext context) {
    // Keeps the activity recorder alive for the whole app.
    ref.watch(activityRecorderProvider);
    ref.watch(androidUsageImporterProvider);
    ref.watch(reminderServiceProvider);
    ref.watch(trayControllerProvider)?.askCloseAction = _askCloseAction;
    // Opening a task (e.g. from a reminder) shows the Tasks tab.
    ref.listen(selectedTaskProvider, (_, id) {
      if (id == null) return;
      // E.g. a reminder was clicked while the window was in the tray.
      ref.read(trayControllerProvider)?.showWindow();
      if (_tab != 0) setState(() => _tab = 0);
    });
    // Opening a note (e.g. from a task) shows the Notes tab.
    ref.listen(selectedNoteProvider, (_, id) {
      if (id != null && _tab != 1) setState(() => _tab = 1);
    });

    final body = IndexedStack(
      index: _tab,
      children: const [TasksPage(), NotesPage(), CalendarPage(), ActivityPage(), DataPage()],
    );

    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 600;
      final scaffold = Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: wide
                    ? Row(
                        children: [
                          NavigationRail(
                            selectedIndex: _tab,
                            onDestinationSelected: _selectTab,
                            labelType: NavigationRailLabelType.all,
                            destinations: [
                              for (final d in _destinations)
                                NavigationRailDestination(
                                  icon: Icon(d.icon),
                                  selectedIcon: Icon(d.selected),
                                  label: Text(d.label),
                                ),
                            ],
                          ),
                          const VerticalDivider(width: 1),
                          Expanded(child: body),
                        ],
                      )
                    : body,
              ),
              const _RunningBar(),
            ],
          ),
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: _tab,
                onDestinationSelected: _selectTab,
                destinations: [
                  for (final d in _destinations)
                    NavigationDestination(
                        icon: Icon(d.icon), selectedIcon: Icon(d.selected), label: d.label),
                ],
              ),
      );
      // Shortcuts work anywhere in the main window (not inside dialogs).
      return CallbackShortcuts(
        bindings: _shortcuts,
        child: Focus(autofocus: true, child: scaffold),
      );
    });
  }
}

/// Always-visible strip showing the running timer, from any screen.
class _RunningBar extends ConsumerWidget {
  const _RunningBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(runningSessionProvider).value;
    if (running == null) return const SizedBox.shrink();
    final task = ref.watch(taskProvider(running.taskId)).value;
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: scheme.primaryContainer,
      child: InkWell(
        onTap: () => ref.read(selectedTaskProvider.notifier).select(running.taskId),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Icon(Icons.fiber_manual_record, size: 12, color: scheme.error),
              const SizedBox(width: 10),
              Expanded(
                child: Text(task?.title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: scheme.onPrimaryContainer)),
              ),
              ElapsedText(running.startedAt,
                  style: TextStyle(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()])),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: () => pauseSession(context, ref, running),
                icon: const Icon(Icons.pause),
                label: const Text('Pause'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
