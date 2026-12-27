import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// "Ctrl" on Windows/Linux, "Cmd" on macOS: for labels and tooltips.
final shortcutMod = Platform.isMacOS ? 'Cmd' : 'Ctrl';

/// Ctrl on Windows/Linux, Cmd on macOS.
SingleActivator modShortcut(LogicalKeyboardKey key, {bool shift = false}) => Platform.isMacOS
    ? SingleActivator(key, meta: true, shift: shift)
    : SingleActivator(key, control: true, shift: shift);

/// Whether a computer keyboard is the usual input, so shortcut hints are
/// worth showing.
final hasKeyboard = Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// The main window's tabs, in order. [key] is the letter that opens the tab
/// with Alt: always the first letter of its label.
const appTabs = [
  (
    icon: Icons.checklist_outlined,
    selected: Icons.checklist,
    label: 'Tasks',
    key: LogicalKeyboardKey.keyT,
  ),
  (
    icon: Icons.sticky_note_2_outlined,
    selected: Icons.sticky_note_2,
    label: 'Notes',
    key: LogicalKeyboardKey.keyN,
  ),
  (
    icon: Icons.calendar_month_outlined,
    selected: Icons.calendar_month,
    label: 'Calendar',
    key: LogicalKeyboardKey.keyC,
  ),
  (
    icon: Icons.insights_outlined,
    selected: Icons.insights,
    label: 'Activity',
    key: LogicalKeyboardKey.keyA,
  ),
  (
    icon: Icons.storage_outlined,
    selected: Icons.storage,
    label: 'Data',
    key: LogicalKeyboardKey.keyD,
  ),
];

/// The shortcuts, as the help dialog lists them.
List<(String keys, String action)> shortcutList() => [
  ('$shortcutMod+N', 'New task (a note on the Notes tab)'),
  ('$shortcutMod+Shift+N', 'New note'),
  ('Space', 'Start the selected task, or pause the timer'),
  ('$shortcutMod+Space', 'The same, while typing'),
  ('Alt+T, N, C, A, D', 'Go to Tasks, Notes, Calendar, Activity, Data'),
  ('$shortcutMod+1 … $shortcutMod+5', 'Go to a tab by position'),
  ('?', 'Show this list'),
];

/// True when keyboard focus is in a text field, so plain keys type text.
bool isTyping() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  return context.widget is EditableText ||
      context.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// A tab label with its shortcut letter underlined.
class TabLabel extends StatelessWidget {
  const TabLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    if (!hasKeyboard || label.isEmpty) return Text(label);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: label[0],
            style: const TextStyle(decoration: TextDecoration.underline),
          ),
          TextSpan(text: label.substring(1)),
        ],
      ),
    );
  }
}

/// The main window's keyboard shortcuts, active anywhere in [child] (not in
/// dialogs, which are routes of their own).
///
/// Plain keys (Space, ?) are left alone while a text field has focus, so they
/// still type; shortcuts with Ctrl or Alt work everywhere.
class AppShortcuts extends StatefulWidget {
  const AppShortcuts({
    super.key,
    required this.onNew,
    required this.onNewNote,
    required this.onToggleTimer,
    required this.onShowShortcuts,
    required this.onSelectTab,
    required this.child,
  });

  final VoidCallback onNew;
  final VoidCallback onNewNote;
  final VoidCallback onToggleTimer;
  final VoidCallback onShowShortcuts;
  final ValueChanged<int> onSelectTab;
  final Widget child;

  @override
  State<AppShortcuts> createState() => _AppShortcutsState();
}

class _AppShortcutsState extends State<AppShortcuts> {
  final _node = FocusNode(debugLabel: 'AppShortcuts');

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_reclaimFocus);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_reclaimFocus);
    _node.dispose();
    super.dispose();
  }

  /// When a text field gives up focus, focus goes to the page's scope, above
  /// this widget, and key presses would no longer reach it. Take it back.
  /// Focus in a dialog is in another scope and is left alone.
  void _reclaimFocus() {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary != _node.enclosingScope) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && FocusManager.instance.primaryFocus == _node.enclosingScope) {
        _node.requestFocus();
      }
    });
  }

  /// (activator, action, works while typing)
  List<(ShortcutActivator, VoidCallback, bool)> get _bindings => [
    (modShortcut(LogicalKeyboardKey.keyN), widget.onNew, true),
    (modShortcut(LogicalKeyboardKey.keyN, shift: true), widget.onNewNote, true),
    (const SingleActivator(LogicalKeyboardKey.space), widget.onToggleTimer, false),
    (modShortcut(LogicalKeyboardKey.space), widget.onToggleTimer, true),
    (const CharacterActivator('?'), widget.onShowShortcuts, false),
    (modShortcut(LogicalKeyboardKey.slash), widget.onShowShortcuts, true),
    for (final (i, tab) in appTabs.indexed) ...[
      (SingleActivator(tab.key, alt: true), () => widget.onSelectTab(i), true),
      (modShortcut(_digits[i]), () => widget.onSelectTab(i), true),
    ],
  ];

  static const _digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
  ];

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // Holding a key down doesn't repeat the action (Space would flip the
    // timer on and off).
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    for (final (activator, action, whileTyping) in _bindings) {
      if (!activator.accepts(event, HardwareKeyboard.instance)) continue;
      if (!whileTyping && isTyping()) return KeyEventResult.ignored;
      action();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _node, autofocus: true, onKeyEvent: _onKey, child: widget.child);
}

/// Tooltip for a start/pause timer button, naming the key that does the same.
String timerTooltip({required bool running}) {
  final action = running ? 'Pause timer' : 'Start timer';
  return hasKeyboard ? '$action (Space)' : action;
}
