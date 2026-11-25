import 'package:material_ui/material_ui.dart';

/// Shows an item that was selected from anywhere in the app (a list, a
/// reminder, the running bar, a link from another tab).
///
/// Pages opened on top of the tabs (a task opened on a phone, a session
/// page) are closed first, so the tab underneath is what the user sees. An
/// open dialog is left alone, so nothing the user is typing is thrown away.
///
/// With [push] (narrow layouts, which have no detail pane), [page] is then
/// opened on top. Skipped while a dialog is open.
void revealSelection(BuildContext context, {required bool push, required WidgetBuilder page}) {
  final nav = Navigator.of(context);
  var dialogOpen = false;
  nav.popUntil((route) {
    if (route is PopupRoute) dialogOpen = true;
    return route.isFirst || route is PopupRoute;
  });
  if (push && !dialogOpen) nav.push(MaterialPageRoute(builder: page));
}
