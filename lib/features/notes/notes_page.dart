import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/links.dart';
import '../../core/navigation.dart';
import '../../core/widgets.dart';
import '../../core/shortcuts.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import 'vault.dart';

IconData noteIcon(NoteKind k) => switch (k) {
      NoteKind.text => Icons.notes,
      NoteKind.link => Icons.link,
      NoteKind.password => Icons.lock_outline,
    };

String noteKindLabel(NoteKind k) => switch (k) {
      NoteKind.text => 'Note',
      NoteKind.link => 'Link',
      NoteKind.password => 'Password',
    };

bool _isBlank(UserNote n) =>
    n.title.trim().isEmpty &&
    n.body.trim().isEmpty &&
    n.url.trim().isEmpty &&
    n.username.trim().isEmpty &&
    n.secret.isEmpty;

/// Creates a note and opens it for editing.
Future<void> createNote(WidgetRef ref, NoteKind kind, {int? taskId}) async {
  final id = await ref.read(databaseProvider).createUserNote(kind, taskId: taskId);
  ref.read(selectedNoteProvider.notifier).select(id);
}

/// Shows "Couldn't unlock" style feedback for an unlock attempt.
Future<bool> unlockVault(BuildContext context, WidgetRef ref) async {
  final r = await ref.read(vaultProvider.notifier).unlock();
  if (r == UnlockResult.unavailable && context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Set up a device lock first'),
        content: const Text(
            'Password notes are unlocked with your device\'s own lock. On Windows, set up '
            'Windows Hello (PIN, fingerprint or face) in Settings → Accounts → Sign-in options. '
            'On a phone, set a screen lock.'),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );
  }
  return r == UnlockResult.unlocked;
}

/// List + editor on wide screens; list → editor on narrow ones.
///
/// Opening a note always goes through [selectedNoteProvider], wherever it
/// comes from (this list, a task's linked notes, a shortcut), and this page
/// shows it: in the editor pane, or on narrow screens as a page on top.
class NotesPage extends ConsumerStatefulWidget {
  const NotesPage({super.key});

  @override
  ConsumerState<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends ConsumerState<NotesPage> {
  /// From the last layout; decides whether a selection opens a page.
  bool _wide = true;

  @override
  void initState() {
    super.initState();
    ref.listenManual(selectedNoteProvider, (_, id) {
      if (id == null || !mounted) return;
      revealSelection(
        context,
        push: !_wide,
        page: (_) => Scaffold(appBar: AppBar(), body: NoteEditor(noteId: id)),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final wide = _wide = c.maxWidth >= 760;
      final selected = ref.watch(selectedNoteProvider);
      final list = _NoteListPane(
        onOpen: (id) => ref.read(selectedNoteProvider.notifier).select(id),
      );
      if (!wide) return list;
      return Row(
        children: [
          SizedBox(width: 360, child: list),
          const VerticalDivider(width: 1),
          Expanded(
            child: selected == null
                ? const _EmptyEditor()
                : NoteEditor(key: ValueKey(selected), noteId: selected),
          ),
        ],
      );
    });
  }
}

class _EmptyEditor extends StatelessWidget {
  const _EmptyEditor();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.sticky_note_2_outlined, size: 48, color: color),
        const SizedBox(height: 12),
        Text('Select a note, or create one with New', style: TextStyle(color: color)),
      ]),
    );
  }
}

class _NoteListPane extends ConsumerStatefulWidget {
  const _NoteListPane({required this.onOpen});

  final void Function(int id) onOpen;

  @override
  ConsumerState<_NoteListPane> createState() => _NoteListPaneState();
}

class _NoteListPaneState extends ConsumerState<_NoteListPane> {
  final _search = TextEditingController();
  NoteKind? _filter;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(UserNote n, String q) {
    if (_filter != null && n.kind != _filter) return false;
    if (q.isEmpty) return true;
    bool has(String s) => s.toLowerCase().contains(q);
    // Password notes are searchable by title only, so nothing secret leaks.
    if (n.kind == NoteKind.password) return has(n.title);
    return has(n.title) || has(n.body) || has(n.url);
  }

  @override
  Widget build(BuildContext context) {
    final notes = ref.watch(userNotesProvider);
    final tasks = {for (final t in ref.watch(tasksProvider).value ?? const <Task>[]) t.id: t};
    final selected = ref.watch(selectedNoteProvider);
    final q = _search.text.trim().toLowerCase();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  decoration: InputDecoration(
                    hintText: 'Search notes',
                    prefixIcon: const Icon(Icons.search),
                    border: const OutlineInputBorder(),
                    isDense: true,
                    suffixIcon: q.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(_search.clear)),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 8),
              MenuAnchor(
                builder: (context, controller, _) => Tooltip(
                  message: hasKeyboard ? 'New note ($shortcutMod+N)' : 'New note',
                  child: FilledButton.icon(
                    onPressed: () => controller.isOpen ? controller.close() : controller.open(),
                    icon: const Icon(Icons.add),
                    label: const Text('New'),
                  ),
                ),
                menuChildren: [
                  for (final k in NoteKind.values)
                    MenuItemButton(
                      leadingIcon: Icon(noteIcon(k)),
                      onPressed: () async {
                        setState(() => _filter = null);
                        if (k == NoteKind.password && !await unlockVault(context, ref)) return;
                        // Selecting it opens it (see NotesPage).
                        await createNote(ref, k);
                      },
                      child: Text(noteKindLabel(k)),
                    ),
                ],
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final (label, kind) in const [
                ('All', null),
                ('Notes', NoteKind.text),
                ('Links', NoteKind.link),
                ('Passwords', NoteKind.password),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: _filter == kind,
                    onSelected: (_) => setState(() => _filter = kind),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: notes.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Could not load notes: ${describeError(e)}')),
            data: (all) {
              final visible = all.where((n) => _matches(n, q)).toList();
              if (visible.isEmpty) {
                return Center(
                  child: Text(all.isEmpty ? 'No notes yet. Create one with New.' : 'No matching notes',
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                );
              }
              return ListView.builder(
                itemCount: visible.length,
                itemBuilder: (context, i) {
                  final n = visible[i];
                  return NoteListTile(
                    note: n,
                    task: n.taskId == null ? null : tasks[n.taskId],
                    selected: selected == n.id,
                    onTap: () => widget.onOpen(n.id),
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

/// A note in a list. Password notes show only their title.
class NoteListTile extends StatelessWidget {
  const NoteListTile({
    super.key,
    required this.note,
    required this.onTap,
    this.task,
    this.selected = false,
  });

  final UserNote note;
  final Task? task;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final n = note;
    final subtitle = switch (n.kind) {
      NoteKind.text => n.body.trim().replaceAll(RegExp(r'\s+'), ' '),
      NoteKind.link => toWebUri(n.url)?.host ?? n.url,
      NoteKind.password => '••••••••',
    };
    return ListTile(
      selected: selected,
      selectedTileColor: scheme.secondaryContainer.withValues(alpha: 0.5),
      onTap: onTap,
      leading: Icon(noteIcon(n.kind)),
      title: Text(n.title.trim().isEmpty ? 'Untitled' : n.title,
          maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (subtitle.isNotEmpty) subtitle,
          if (task != null) 'Task: ${task!.title}',
        ].join('  ·  ').ifEmpty(formatWhen(n.updatedAt)),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (n.pinned) Icon(Icons.push_pin, size: 16, color: scheme.primary),
          if (n.kind == NoteKind.link && toWebUri(n.url) != null)
            IconButton(
              tooltip: 'Open link',
              icon: const Icon(Icons.open_in_new),
              onPressed: () => openLink(n.url),
            ),
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// View / edit one note.
class NoteEditor extends ConsumerStatefulWidget {
  const NoteEditor({super.key, required this.noteId});

  final int noteId;

  @override
  ConsumerState<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends ConsumerState<NoteEditor> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _secret = TextEditingController();
  int? _taskId;
  bool _editing = false;
  bool _initialised = false;
  bool _showSecret = false;
  String? _urlError;

  List<TextEditingController> get _controllers => [_title, _body, _url, _username, _secret];

  /// Kept for [dispose], where `ref` can no longer be used.
  late final AppDatabase _db;

  /// The note as it was when editing started.
  UserNote? _original;

  /// True while [_save] is writing.
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _db = ref.read(databaseProvider);
    // Typing counts as activity, so password notes don't lock mid-edit.
    for (final c in _controllers) {
      c.addListener(_onTyping);
    }
    // New notes open straight into editing.
    ref.listenManual(userNoteProvider(widget.noteId), (_, next) {
      final n = next.value;
      if (_initialised || n == null) return;
      _initialised = true;
      final locked = n.kind == NoteKind.password && !ref.read(vaultProvider);
      if (_isBlank(n) && !locked) _startEditing(n);
    }, fireImmediately: true);
    // If password notes lock while editing (timeout or leaving the app),
    // save what was typed instead of throwing it away.
    ref.listenManual(vaultProvider, (wasUnlocked, unlocked) {
      if (wasUnlocked != true || unlocked || !_editing) return;
      final n = ref.read(userNoteProvider(widget.noteId)).value;
      if (n != null && n.kind == NoteKind.password) _save(n);
    });
  }

  void _onTyping() {
    if (_editing) ref.read(vaultProvider.notifier).touch();
  }

  @override
  void dispose() {
    _keepUnsavedEdits();
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  /// The editor is closing while still in edit mode: another note was
  /// opened, a new one created, or Back pressed on a phone. Save what was
  /// typed rather than lose it; drop a new note that was left empty.
  void _keepUnsavedEdits() {
    final n = _original;
    // A save already on its way (Save clicked, or the vault locking) has
    // the same text; writing it twice would only bump the edit time again.
    if (!_editing || _saving || n == null) return;
    final empty = [_title, _body, _url, _username].every((c) => c.text.trim().isEmpty) &&
        _secret.text.isEmpty;
    final Future<void> job;
    if (empty && _isBlank(n)) {
      job = _db.deleteUserNote(n.id);
    } else if (_changed(n)) {
      job = _db.updateUserNote(n.id, _fields());
    } else {
      return;
    }
    job.catchError((Object e) => debugPrint('Could not keep note edits: ${describeError(e)}'));
  }

  bool _changed(UserNote n) =>
      _title.text.trim() != n.title ||
      _body.text.trimRight() != n.body ||
      _url.text.trim() != n.url ||
      _username.text.trim() != n.username ||
      _secret.text != n.secret ||
      _taskId != n.taskId;

  UserNotesCompanion _fields() => UserNotesCompanion(
        title: Value(_title.text.trim()),
        body: Value(_body.text.trimRight()),
        url: Value(_url.text.trim()),
        username: Value(_username.text.trim()),
        secret: Value(_secret.text),
        taskId: Value(_taskId),
      );

  void _startEditing(UserNote n) {
    _original = n;
    _title.text = n.title;
    _body.text = n.body;
    _url.text = n.url;
    _username.text = n.username;
    _secret.text = n.secret;
    _taskId = n.taskId;
    _urlError = null;
    setState(() => _editing = true);
  }

  Future<void> _save(UserNote n) async {
    final url = _url.text.trim();
    if (n.kind == NoteKind.link && url.isNotEmpty && toWebUri(url) == null) {
      setState(() => _urlError = 'Enter a web address, e.g. example.com');
      return;
    }
    _saving = true;
    try {
      await ref.read(databaseProvider).updateUserNote(n.id, _fields());
    } catch (e) {
      _saving = false;
      _toast('Could not save the note: ${describeError(e)}');
      return;
    }
    _saving = false;
    if (mounted) setState(() => _editing = false);
  }

  Future<void> _cancel(UserNote n) async {
    // A brand-new note that was never filled in isn't worth keeping.
    if (_isBlank(n)) {
      await _delete(n, confirm: false);
      return;
    }
    setState(() => _editing = false);
  }

  Future<void> _delete(UserNote n, {bool confirm = true}) async {
    if (confirm) {
      final ok = await confirmDelete(context,
          title: 'Delete note?',
          message: '"${n.title.isEmpty ? 'Untitled' : n.title}" will be permanently deleted.');
      if (!ok) return;
    }
    _editing = false; // nothing to keep when the editor closes
    ref.read(selectedNoteProvider.notifier).select(null);
    await ref.read(databaseProvider).deleteUserNote(n.id);
    if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final n = ref.watch(userNoteProvider(widget.noteId)).value;
    if (n == null) return const SizedBox.shrink();
    final unlocked = ref.watch(vaultProvider);
    final locked = n.kind == NoteKind.password && !unlocked;

    // While locked, the form is hidden; any edit in progress is saved by
    // the vault listener in initState.
    final editing = _editing && !locked;

    final theme = Theme.of(context);
    final task = n.taskId == null ? null : ref.watch(taskProvider(n.taskId!)).value;

    return Listener(
      // Any activity keeps password notes unlocked.
      onPointerDown: (_) => ref.read(vaultProvider.notifier).touch(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 16, 16, 32),
        children: [
          Row(
            children: [
              Icon(noteIcon(n.kind), size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Text(noteKindLabel(n.kind),
                  style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary)),
              const Spacer(),
              if (editing) ...[
                TextButton(onPressed: () => _cancel(n), child: const Text('Cancel')),
                const SizedBox(width: 8),
                FilledButton(onPressed: () => _save(n), child: const Text('Save')),
              ] else ...[
                if (!locked)
                  FilledButton.tonalIcon(
                      onPressed: () => _startEditing(n),
                      icon: const Icon(Icons.edit),
                      label: const Text('Edit')),
                if (n.kind == NoteKind.password && unlocked)
                  IconButton(
                      tooltip: 'Lock password notes',
                      icon: const Icon(Icons.lock),
                      onPressed: () => ref.read(vaultProvider.notifier).lock()),
                IconButton(
                  tooltip: n.pinned ? 'Unpin' : 'Pin to top',
                  icon: Icon(n.pinned ? Icons.push_pin : Icons.push_pin_outlined),
                  onPressed: () => ref.read(databaseProvider).setUserNotePinned(n.id, !n.pinned),
                ),
                IconButton(
                    tooltip: 'Delete',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _delete(n)),
              ],
            ],
          ),
          const SizedBox(height: 12),
          if (locked)
            _LockedView(note: n)
          else if (editing)
            _buildForm(n)
          else
            _buildView(n, task),
          const SizedBox(height: 24),
          Text(
            'Created ${formatWhen(n.createdAt)} · Edited ${formatWhen(n.updatedAt)}',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildForm(UserNote n) {
    final tasks = ref.watch(tasksProvider).value ?? const <Task>[];
    final isPassword = n.kind == NoteKind.password;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _title,
          autofocus: true,
          decoration: InputDecoration(
              labelText: isPassword ? 'Name (e.g. Gmail)' : 'Title',
              border: const OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        if (n.kind == NoteKind.link) ...[
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: 'Link',
              hintText: 'https://…',
              errorText: _urlError,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (isPassword) ...[
          TextField(
            controller: _username,
            decoration: const InputDecoration(
                labelText: 'Username or email', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _secret,
            obscureText: !_showSecret,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Password',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: _showSecret ? 'Hide' : 'Show',
                icon: Icon(_showSecret ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showSecret = !_showSecret),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
                labelText: 'Website (optional)', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _body,
          minLines: n.kind == NoteKind.text ? 8 : 3,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(
            labelText: n.kind == NoteKind.text ? 'Note' : 'Notes (optional)',
            hintText: n.kind == NoteKind.text ? 'Links you paste here become clickable.' : null,
            alignLabelWithHint: true,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<int?>(
          initialValue: tasks.any((t) => t.id == _taskId) ? _taskId : null,
          decoration: const InputDecoration(
              labelText: 'Linked task (optional)', border: OutlineInputBorder()),
          items: [
            const DropdownMenuItem(value: null, child: Text('None')),
            for (final t in tasks)
              DropdownMenuItem(
                  value: t.id,
                  child: Text(t.status == TaskStatus.done ? '${t.title} (done)' : t.title,
                      overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => setState(() => _taskId = v),
        ),
        if (isPassword) ...[
          const SizedBox(height: 12),
          Text(
            'Password notes are hidden behind your device lock and never included in exports. '
            'They are not encrypted: backups contain them, so keep backup files private.',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }

  Widget _buildView(UserNote n, Task? task) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(n.title.isEmpty ? 'Untitled' : n.title, style: theme.textTheme.headlineSmall),
        if (task != null) ...[
          const SizedBox(height: 8),
          ActionChip(
            avatar: const Icon(Icons.checklist, size: 18),
            label: Text('Task: ${task.title}'),
            onPressed: () => ref.read(selectedTaskProvider.notifier).select(task.id),
          ),
        ],
        const SizedBox(height: 16),
        if (n.kind == NoteKind.link) ...[
          if (toWebUri(n.url) != null)
            Card.outlined(
              child: ListTile(
                leading: const Icon(Icons.public),
                title: Text(toWebUri(n.url)!.host),
                subtitle: Text(n.url, maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: Wrap(spacing: 4, children: [
                  IconButton(
                    tooltip: 'Copy link',
                    icon: const Icon(Icons.copy),
                    onPressed: () => _copy(n.url, 'Link copied'),
                  ),
                  FilledButton.icon(
                    onPressed: () => openLink(n.url),
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Open'),
                  ),
                ]),
                onTap: () => openLink(n.url),
              ),
            )
          else
            Text('No link yet.', style: muted),
          const SizedBox(height: 16),
        ],
        if (n.kind == NoteKind.password) ...[
          _SecretRow(
            label: 'Username',
            value: n.username,
            onCopy: () => _copy(n.username, 'Username copied'),
          ),
          _SecretRow(
            label: 'Password',
            value: n.secret,
            hidden: !_showSecret,
            onToggle: () => setState(() => _showSecret = !_showSecret),
            onCopy: () async {
              await copySecret(n.secret);
              _toast('Password copied. It will be cleared from the clipboard in '
                  '${clipboardTimeout.inSeconds} seconds.');
            },
          ),
          if (n.url.isNotEmpty)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Website', style: theme.textTheme.labelMedium),
              subtitle: LinkifiedText(toWebUri(n.url) == null ? n.url : toWebUri(n.url).toString()),
              trailing: IconButton(
                  tooltip: 'Open website',
                  icon: const Icon(Icons.open_in_new),
                  onPressed: () => openLink(n.url)),
            ),
          const SizedBox(height: 8),
        ],
        if (n.body.trim().isNotEmpty)
          LinkifiedText(n.body, selectable: true, style: theme.textTheme.bodyLarge)
        else if (n.kind == NoteKind.text)
          Text('Empty note. Click Edit to write something.', style: muted),
      ],
    );
  }

  Future<void> _copy(String text, String message) async {
    await Clipboard.setData(ClipboardData(text: text));
    _toast(message);
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}

class _SecretRow extends StatelessWidget {
  const _SecretRow({
    required this.label,
    required this.value,
    required this.onCopy,
    this.hidden = false,
    this.onToggle,
  });

  final String label;
  final String value;
  final bool hidden;
  final VoidCallback onCopy;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: theme.textTheme.labelMedium),
      subtitle: Text(
        value.isEmpty ? '—' : (hidden ? '•' * value.length.clamp(8, 16) : value),
        style: theme.textTheme.titleMedium?.copyWith(fontFamily: hidden ? null : 'monospace'),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onToggle != null)
            IconButton(
              tooltip: hidden ? 'Show' : 'Hide',
              icon: Icon(hidden ? Icons.visibility : Icons.visibility_off),
              onPressed: onToggle,
            ),
          IconButton(
              tooltip: 'Copy', icon: const Icon(Icons.copy), onPressed: value.isEmpty ? null : onCopy),
        ],
      ),
    );
  }
}

class _LockedView extends ConsumerWidget {
  const _LockedView({required this.note});

  final UserNote note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(note.title.isEmpty ? 'Untitled' : note.title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 24),
        Card.filled(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Row(
              children: [
                Icon(Icons.lock, size: 40, color: theme.colorScheme.primary),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Password notes are locked', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        'Unlock with Windows Hello, fingerprint or your device PIN. '
                        'They lock again after ${vaultTimeout.inMinutes} minutes without use '
                        'or when you leave the app.',
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                FilledButton.icon(
                  onPressed: () => unlockVault(context, ref),
                  icon: const Icon(Icons.lock_open),
                  label: const Text('Unlock'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
