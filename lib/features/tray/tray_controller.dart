import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tray_manager/tray_manager.dart' as tray;
import 'package:window_manager/window_manager.dart' as win;

import '../../data/database.dart';
import '../../data/providers.dart';
import '../activity/activity_providers.dart';

/// What the window's close button does.
enum CloseAction { ask, tray, quit }

const _kCloseAction = 'close_action';

/// The user's saved choice for the close button.
class CloseActionSetting extends AsyncNotifier<CloseAction> {
  @override
  Future<CloseAction> build() async {
    final v = await ref.watch(databaseProvider).getSetting(_kCloseAction);
    return CloseAction.values.firstWhere((a) => a.name == v, orElse: () => CloseAction.ask);
  }

  Future<void> set(CloseAction value) async {
    state = AsyncData(value);
    await ref.read(databaseProvider).setSetting(_kCloseAction, value.name);
  }
}

final closeActionProvider =
    AsyncNotifierProvider<CloseActionSetting, CloseAction>(CloseActionSetting.new);

/// Keeps TaskTrail running in the Windows system tray, so activity tracking
/// and reminders continue after the window is closed.
///
/// - Clicking the tray icon shows the window.
/// - Right-clicking opens a menu: Open, Pause the running timer, Quit.
/// - The close button hides to the tray, quits, or asks first, depending on
///   [closeActionProvider].
class TrayController {
  TrayController(this._ref);

  final Ref _ref;

  /// Asks the user what the close button should do. Set by the main window,
  /// which can show dialogs. Returns null if the user cancelled.
  Future<(CloseAction, bool remember)?> Function()? askCloseAction;

  win.Window? _window;
  tray.TrayIcon? _icon;
  tray.Menu? _menu;
  final _menuItems = <tray.MenuItem>[];
  bool _quitting = false;

  void start() {
    _window = win.WindowManager.instance.getCurrent();
    final icon = tray.TrayIcon.create();
    if (_window == null || icon == null) {
      debugPrint('Tray icon unavailable');
      return;
    }
    _icon = icon
      ..icon = tray.ImageAsset.fromAsset('assets/tray_icon.ico')
      ..setTooltip('TaskTrail')
      ..setContextMenuTrigger(tray.ContextMenuTrigger.rightClicked)
      ..setVisible(true);
    icon.addListener((event) {
      if (event is tray.TrayIconClickedEvent || event is tray.TrayIconDoubleClickedEvent) {
        showWindow();
      }
    });
    _window!.addListener((event) {
      if (event is win.WindowCloseRequestedEvent && !_quitting) {
        // Decide ourselves; the window stays until we hide or quit.
        event.request.cancel();
        unawaited(_onCloseRequested());
      }
    });
    update(null, null);
  }

  Future<void> _onCloseRequested() async {
    var action = await _ref.read(closeActionProvider.future);
    if (action == CloseAction.ask) {
      final answer = await askCloseAction?.call();
      if (answer == null) return; // cancelled: keep the window open
      final (chosen, remember) = answer;
      if (remember) await _ref.read(closeActionProvider.notifier).set(chosen);
      action = chosen;
    }
    if (action == CloseAction.quit) {
      await quit();
    } else {
      _window?.hide();
    }
  }

  /// Brings the window back from the tray (or from minimised).
  void showWindow() {
    final w = _window;
    if (w == null) return;
    if (w.isMinimized) w.restore();
    if (!w.isVisible) w.show();
    w.focus();
  }

  /// Saves the current app-activity record, removes the tray icon and
  /// closes the app.
  Future<void> quit() async {
    _quitting = true;
    await _ref.read(activityRecorderProvider)?.stop();
    _icon?.setVisible(false);
    _window?.close();
  }

  /// Refreshes the tooltip and menu for the running timer.
  void update(Session? running, String? taskTitle) {
    final icon = _icon;
    if (icon == null) return;
    icon.setTooltip(running == null ? 'TaskTrail' : 'TaskTrail – ${taskTitle ?? 'timer'} running');

    tray.MenuItem item(String label, void Function() onClick) {
      final i = tray.MenuItem.createWithLabelAndType(label, tray.MenuItemType.normal)!;
      i.addListener((e) {
        if (e is tray.MenuItemClickedEvent) onClick();
      });
      return i;
    }

    final items = <tray.MenuItem>[
      item('Open TaskTrail', showWindow),
      if (running != null)
        item('Pause “${taskTitle ?? 'timer'}”',
            () => _ref.read(databaseProvider).stopSession(running.id)),
      tray.MenuItem.createWithLabelAndType('', tray.MenuItemType.separator)!,
      item('Quit TaskTrail', () => unawaited(quit())),
    ];
    final menu = tray.Menu.create()!;
    for (final i in items) {
      menu.addItem(i);
    }
    icon.setContextMenu(menu);

    // The old menu may be the one whose click is running right now, so
    // release it on the next turn rather than immediately.
    final oldMenu = _menu;
    final oldItems = List.of(_menuItems);
    Timer.run(() {
      for (final i in oldItems) {
        i.dispose();
      }
      oldMenu?.dispose();
    });
    _menu = menu;
    _menuItems
      ..clear()
      ..addAll(items);
  }

  void dispose() {
    _icon?.setVisible(false);
    _icon?.dispose();
    for (final i in _menuItems) {
      i.dispose();
    }
    _menu?.dispose();
  }
}

/// The tray, on Windows only. Keeps its menu in step with the running timer.
final trayControllerProvider = Provider<TrayController?>((ref) {
  if (!Platform.isWindows) return null;
  final controller = TrayController(ref)..start();
  ref.listen(runningSessionProvider, (_, next) async {
    final s = next.value;
    final title = s == null
        ? null
        : (await ref.read(databaseProvider).watchTask(s.taskId).first)?.title;
    controller.update(s, title);
  }, fireImmediately: true);
  ref.onDispose(controller.dispose);
  return controller;
});
