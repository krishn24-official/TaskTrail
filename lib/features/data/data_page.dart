import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_log.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/widgets.dart';
import '../../data/data_management.dart';
import '../../data/providers.dart';
import '../activity/activity_providers.dart';
import '../reminders/reminder_providers.dart';
import '../tray/tray_controller.dart';

const _backupType = XTypeGroup(label: 'TaskTrail backup', extensions: ['sqlite']);

/// Phones have no "Save as" or folder dialogs here. Files are written to the
/// app's private cache, then handed to the system share sheet, where the user
/// picks where they go (Files on this phone, a drive, email...).
final _isPhone = Platform.isAndroid || Platform.isIOS;

/// A fresh, empty cache folder for files about to be shared. Old ones are
/// removed first so the cache never fills up with past exports.
Future<Directory> _shareFolder(String name) async {
  final dir = Directory(p.join((await getTemporaryDirectory()).path, 'share', name));
  if (await dir.exists()) await dir.delete(recursive: true);
  await dir.create(recursive: true);
  return dir;
}

/// Opens the share sheet for [paths]. True if the user picked a destination.
Future<bool> _shareFiles(List<String> paths, {required String subject}) async {
  final result = await SharePlus.instance.share(ShareParams(
    files: [for (final f in paths) XFile(f)],
    subject: subject,
  ));
  return result.status == ShareResultStatus.success;
}

/// Backup & restore, CSV export and clean-up. All local; nothing is uploaded.
class DataPage extends ConsumerStatefulWidget {
  const DataPage({super.key});

  @override
  ConsumerState<DataPage> createState() => _DataPageState();
}

class _DataPageState extends ConsumerState<DataPage> {
  String? _busy;
  bool _completedOnly = false;
  bool _includeTitles = false;
  bool _rawTables = false;
  bool _myNotes = true;
  int _olderThanDays = 90;
  bool _summarise = true;
  bool _deleteActivity = false;
  bool _deleteTasks = false;
  CleanupCounts? _preview;

  DataManager get _dm => ref.read(dataManagerProvider);

  CleanupOptions get _options {
    final today = startOfDay(DateTime.now());
    return CleanupOptions(
      before: DateTime(today.year, today.month, today.day - _olderThanDays),
      summariseActivity: _summarise && !_deleteActivity,
      deleteActivity: _deleteActivity,
      deleteCompletedTasks: _deleteTasks,
    );
  }

  @override
  void initState() {
    super.initState();
    _refreshPreview();
  }

  Future<void> _refreshPreview() async {
    final o = _options;
    final counts = o.isEmpty ? const CleanupCounts() : await _dm.previewCleanup(o);
    if (mounted) setState(() => _preview = counts);
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? Theme.of(context).colorScheme.error : null,
      duration: Duration(seconds: error ? 8 : 5),
    ));
  }

  /// Runs [job] with a progress label, reporting errors to the user.
  Future<T?> _run<T>(String label, Future<T> Function() job) async {
    setState(() => _busy = label);
    try {
      return await job();
    } on UnimplementedError {
      _toast('This isn\'t supported on this device yet.', error: true);
    } catch (e) {
      _toast('$label failed: ${e is FormatException ? e.message : describeError(e)}', error: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    return null;
  }

  /// Runs a file or folder picker. Some platforms (e.g. Android) don't
  /// support every picker; say so instead of failing silently.
  Future<T?> _pick<T>(Future<T?> Function() picker) async {
    try {
      return await picker();
    } on UnimplementedError {
      _toast("This isn't supported on this device yet.", error: true);
    } catch (e) {
      _toast('Could not open the file picker: ${describeError(e)}', error: true);
    }
    return null;
  }

  String get _stamp => DateFormat('yyyy-MM-dd').format(DateTime.now());

  /// Asks where to save, writes and verifies the backup. Returns its path,
  /// or null if nothing was saved.
  Future<String?> _backup() async {
    if (_isPhone) return _backupViaShare();
    final loc = await _pick(() => getSaveLocation(
          acceptedTypeGroups: const [_backupType],
          suggestedName: 'TaskTrail backup $_stamp.sqlite',
          confirmButtonText: 'Save backup',
        ));
    if (loc == null) return null;
    var path = loc.path;
    if (p.extension(path).isEmpty) path = '$path.sqlite';
    return _run('Backup', () async {
      await _dm.backupTo(path);
      ref.invalidate(storageStatsProvider);
      _toast('Backup saved to $path');
      return path;
    });
  }

  /// Phone: write and verify the backup in the cache, then let the user
  /// choose where to keep it.
  Future<String?> _backupViaShare() => _run<String?>('Backup', () async {
        final dir = await _shareFolder('backup');
        final path = p.join(dir.path, 'TaskTrail backup $_stamp.sqlite');
        await _dm.backupTo(path);
        final shared = await _shareFiles([path], subject: 'TaskTrail backup $_stamp');
        if (!shared) {
          _toast('Backup not saved: no destination was chosen.');
          return null;
        }
        ref.invalidate(storageStatsProvider);
        _toast('Backup created. Keep the file somewhere private.');
        return path;
      });

  Future<void> _restore() async {
    // Android's picker can't filter by ".sqlite", so any file is offered and
    // restoreFrom checks that it really is a TaskTrail backup.
    final file = await _pick(() => openFile(
          acceptedTypeGroups: _isPhone ? const [] : const [_backupType],
          confirmButtonText: 'Restore',
        ));
    if (file == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: Text(
            'All current tasks, sessions, notes and activity will be replaced with the contents '
            'of "${file.name}".\n\nA copy of your current data is saved first, '
            'so you can undo this by restoring that copy.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Restore')),
        ],
      ),
    );
    if (ok != true) return;

    await _run('Restore', () async {
      final support = await getApplicationSupportDirectory();
      final dir = Directory(p.join(support.path, 'backups'));
      await dir.create(recursive: true);
      final safety = p.join(dir.path,
          'before-restore ${DateFormat('yyyy-MM-dd HHmmss').format(DateTime.now())}.sqlite');

      // Pause activity recording so it doesn't write into restored rows.
      final recorder = ref.read(activityRecorderProvider);
      final wasRunning = recorder?.isRunning ?? false;
      await recorder?.stop();
      // On a phone the picked file is a document reference, not a plain
      // path, so copy it into the cache first.
      var source = file.path;
      if (_isPhone) {
        final copy = File(p.join((await _shareFolder('restore')).path, 'backup.sqlite'));
        await copy.writeAsBytes(await file.readAsBytes(), flush: true);
        source = copy.path;
      }
      try {
        await _dm.restoreFrom(source, safetyCopyPath: safety);
      } finally {
        if (wasRunning) recorder?.start();
      }
      ref.read(selectedTaskProvider.notifier).select(null);
      ref.invalidate(storageStatsProvider);
      _toast('Backup restored. Your previous data was saved to $safety');
      await _refreshPreview();
    });
  }

  Future<void> _exportCsv() async {
    final dir = _isPhone
        ? (await _shareFolder('export')).path
        : await _pick(() => getDirectoryPath(confirmButtonText: 'Export here'));
    if (dir == null) return;
    await _run('Export', () async {
      final r = await _dm.export(dir,
          completedOnly: _completedOnly,
          includeWindowTitles: _includeTitles,
          includeRawTables: _rawTables,
          includeMyNotes: _myNotes);
      if (_isPhone) {
        final shared = await _shareFiles(
          [for (final f in r.files) p.join(r.folder, f)],
          subject: 'TaskTrail export $_stamp',
        );
        _toast(shared
            ? 'Exported ${r.files.length} files.'
            : 'Export not saved: no destination was chosen.');
      } else {
        _toast('Exported ${r.files.length} files to ${r.folder}');
      }
    });
  }

  Future<void> _cleanup() async {
    final o = _options;
    final counts = await _dm.previewCleanup(o);
    if (!mounted) return;
    if (counts.isEmpty) {
      _toast('Nothing to clean up for that period.');
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Clean up data?'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('From before ${formatDate(o.before)}:'),
              const SizedBox(height: 8),
              ..._describe(o, counts).map((s) => Text('•  $s')),
              const SizedBox(height: 16),
              const Text('This can\'t be undone without a backup. We recommend saving one first.'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(c).colorScheme.error),
            onPressed: () => Navigator.pop(c, 'nobackup'),
            child: const Text('Clean up without backup'),
          ),
          FilledButton(
              onPressed: () => Navigator.pop(c, 'backup'), child: const Text('Back up, then clean up')),
        ],
      ),
    );
    if (choice == null) return;
    if (choice == 'backup') {
      // Only continue once the backup has been written and verified.
      final saved = await _backup();
      if (saved == null) return;
    }
    await _run('Clean-up', () async {
      await _dm.cleanup(o);
      ref.invalidate(storageStatsProvider);
      _toast('Clean-up done.');
      await _refreshPreview();
    });
  }

  List<String> _describe(CleanupOptions o, CleanupCounts c) => [
        if (o.summariseActivity && c.activityRecords > 0)
          '${_n(c.activityRecords)} app activity records → kept as daily totals per app',
        if (o.deleteActivity && c.activityRecords + c.dailyTotals > 0)
          '${_n(c.activityRecords)} app activity records and ${_n(c.dailyTotals)} daily totals deleted',
        if (o.deleteCompletedTasks && c.tasks > 0)
          '${_n(c.tasks)} completed tasks deleted, with ${_n(c.sessions)} sessions and their notes',
      ];

  static String _n(int n) => NumberFormat.decimalPattern().format(n);

  static String _size(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final stats = ref.watch(storageStatsProvider).value;
    final busy = _busy != null;
    final preview = _preview;
    final o = _options;

    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SectionHeader(
              'Storage on this device',
              trailing: IconButton(
                tooltip: 'Refresh',
                icon: const Icon(Icons.refresh),
                onPressed: busy ? null : () => ref.invalidate(storageStatsProvider),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Card.filled(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: stats == null
                      ? const LinearProgressIndicator()
                      : Wrap(
                          spacing: 32,
                          runSpacing: 12,
                          children: [
                            StatTile('Database size', _size(stats.bytes)),
                            StatTile('Tasks', '${_n(stats.activeTasks)} to do · ${_n(stats.doneTasks)} done'),
                            StatTile('Sessions', _n(stats.sessions)),
                            StatTile('Session notes', _n(stats.notes)),
                            StatTile('My notes',
                                '${_n(stats.userNotes)}${stats.passwordNotes > 0 ? ' (${_n(stats.passwordNotes)} password${stats.passwordNotes == 1 ? '' : 's'})' : ''}'),
                            StatTile('App activity records', _n(stats.activityRecords)),
                            if (stats.dailyTotals > 0)
                              StatTile('Summarised daily totals', _n(stats.dailyTotals)),
                            if (stats.oldestActivity != null)
                              StatTile('Activity since', formatDate(stats.oldestActivity!)),
                          ],
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                  'Everything stays on this device. Backups and exports are saved only where you choose.',
                  style: muted),
            ),

            const SectionHeader('Backup & restore'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                  'A backup is a complete copy of your data that you can restore later, '
                  'here or on another computer. It includes window titles from app activity and '
                  'your password notes in readable form, so keep backup files private.',
                  style: muted),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Wrap(spacing: 12, runSpacing: 8, children: [
                FilledButton.icon(
                    onPressed: busy ? null : _backup,
                    icon: const Icon(Icons.save_alt),
                    label: const Text('Back up…')),
                OutlinedButton.icon(
                    onPressed: busy ? null : _restore,
                    icon: const Icon(Icons.settings_backup_restore),
                    label: const Text('Restore…')),
              ]),
            ),

            const SectionHeader('Export report'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                  'Each task with its sessions and the notes written in them, as a CSV for Excel '
                  'and an HTML report you can open in a browser or print to PDF. Daily app '
                  'activity is included as a separate CSV. Exports can\'t be restored; use a '
                  'backup for that.',
                  style: muted),
            ),
            CheckboxListTile(
              value: _completedOnly,
              onChanged: busy ? null : (v) => setState(() => _completedOnly = v ?? false),
              title: const Text('Only completed tasks'),
              subtitle: const Text('Sessions and notes follow the tasks you export.'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            CheckboxListTile(
              value: _includeTitles,
              onChanged: busy ? null : (v) => setState(() => _includeTitles = v ?? false),
              title: const Text('Include window titles'),
              subtitle: const Text(
                  'Adds every app record with its window title. Titles can contain email '
                  'subjects, document names and websites, so check before sharing.'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            CheckboxListTile(
              value: _myNotes,
              onChanged: busy ? null : (v) => setState(() => _myNotes = v ?? false),
              title: const Text('Include my notes'),
              subtitle: const Text('Notes and links from the Notes tab as their own CSV and HTML '
                  'files. Password notes are never exported.'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            CheckboxListTile(
              value: _rawTables,
              onChanged: busy ? null : (v) => setState(() => _rawTables = v ?? false),
              title: const Text('Also export raw tables'),
              subtitle: const Text('Separate tasks, sessions and notes CSV files, one row per record.'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                    onPressed: busy ? null : _exportCsv,
                    icon: const Icon(Icons.description_outlined),
                    label: const Text('Export…')),
              ),
            ),

            const SectionHeader('Clean up old data'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Text('Older than'),
                  const SizedBox(width: 12),
                  DropdownButton<int>(
                    value: _olderThanDays,
                    items: const [
                      DropdownMenuItem(value: 7, child: Text('7 days')),
                      DropdownMenuItem(value: 30, child: Text('30 days')),
                      DropdownMenuItem(value: 90, child: Text('90 days')),
                      DropdownMenuItem(value: 180, child: Text('6 months')),
                      DropdownMenuItem(value: 365, child: Text('1 year')),
                    ],
                    onChanged: busy
                        ? null
                        : (v) {
                            setState(() => _olderThanDays = v ?? 90);
                            _refreshPreview();
                          },
                  ),
                  const SizedBox(width: 12),
                  Flexible(child: Text('(before ${formatDate(o.before)})', style: muted)),
                ],
              ),
            ),
            CheckboxListTile(
              value: _summarise || _deleteActivity,
              onChanged: busy || _deleteActivity
                  ? null
                  : (v) {
                      setState(() => _summarise = v ?? false);
                      _refreshPreview();
                    },
              title: const Text('Summarise app activity'),
              subtitle: const Text(
                  'Keeps total time per app per day; removes window titles and exact times. '
                  'Frees most of the space.'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            CheckboxListTile(
              value: _deleteActivity,
              onChanged: busy
                  ? null
                  : (v) {
                      setState(() => _deleteActivity = v ?? false);
                      _refreshPreview();
                    },
              title: const Text('Delete app activity completely'),
              subtitle: const Text('Removes the daily totals too.'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            CheckboxListTile(
              value: _deleteTasks,
              onChanged: busy
                  ? null
                  : (v) {
                      setState(() => _deleteTasks = v ?? false);
                      _refreshPreview();
                    },
              title: const Text('Delete completed tasks'),
              subtitle: const Text(
                  'Tasks finished before that date, with their sessions and notes. '
                  'Tasks still to do are never deleted.'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            if (preview != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  o.isEmpty
                      ? 'Choose what to clean up.'
                      : preview.isEmpty
                          ? 'Nothing to clean up for that period.'
                          : 'Will affect: ${_describe(o, preview).join('; ')}.',
                  style: muted,
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: theme.colorScheme.error,
                      foregroundColor: theme.colorScheme.onError),
                  onPressed: busy || o.isEmpty || (preview?.isEmpty ?? true) ? null : _cleanup,
                  icon: const Icon(Icons.cleaning_services_outlined),
                  label: const Text('Clean up…'),
                ),
              ),
            ),
            if (Platform.isWindows) ...[
              const SectionHeader('Window'),
              ListTile(
                leading: const Icon(Icons.close),
                title: const Text('When I close the window'),
                subtitle: const Text('In the tray, activity tracking and reminders keep running.'),
                trailing: DropdownButton<CloseAction>(
                  value: ref.watch(closeActionProvider).value ?? CloseAction.ask,
                  items: const [
                    DropdownMenuItem(value: CloseAction.ask, child: Text('Ask me')),
                    DropdownMenuItem(value: CloseAction.tray, child: Text('Keep running in tray')),
                    DropdownMenuItem(value: CloseAction.quit, child: Text('Quit')),
                  ],
                  onChanged: (v) {
                    if (v != null) ref.read(closeActionProvider.notifier).set(v);
                  },
                ),
              ),
            ],
            if (Platform.isAndroid) const _ExactRemindersTile(),
            const SectionHeader('Diagnostics'),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Error log'),
              subtitle: Text(AppLog.folder ?? 'Not available',
                  maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: AppLog.folder != null && Platform.isWindows
                  ? TextButton(
                      onPressed: () => Process.run('explorer', [AppLog.folder!]),
                      child: const Text('Open folder'),
                    )
                  : null,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                  'Errors are written here so problems can be diagnosed. The log stays on this '
                  'device and never contains your notes or passwords.',
                  style: muted),
            ),
          ],
        ),
        if (busy)
          Positioned.fill(
            child: ColoredBox(
              color: theme.colorScheme.surface.withValues(alpha: 0.6),
              child: Center(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const SizedBox(
                          width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
                      const SizedBox(width: 16),
                      Text('$_busy in progress…'),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Android: reminders arrive at the exact minute only if the user allows
/// "Alarms & reminders" for TaskTrail; otherwise Android may delay them a
/// little to save battery.
class _ExactRemindersTile extends ConsumerStatefulWidget {
  const _ExactRemindersTile();

  @override
  ConsumerState<_ExactRemindersTile> createState() => _ExactRemindersTileState();
}

class _ExactRemindersTileState extends ConsumerState<_ExactRemindersTile>
    with WidgetsBindingObserver {
  bool? _exact;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Re-check when the user comes back from the system settings page.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final exact = await ref.read(localNotifierProvider).canUseExactTimes();
    if (!mounted) return;
    final changed = _exact != null && _exact != exact;
    setState(() => _exact = exact);
    // Re-schedule with the new precision.
    if (changed) ref.invalidate(reminderServiceProvider);
  }

  @override
  Widget build(BuildContext context) {
    final exact = _exact;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Reminders'),
        ListTile(
          leading: Icon(exact == true ? Icons.alarm_on : Icons.alarm),
          title: const Text('Exact reminder times'),
          subtitle: Text(exact == true
              ? 'On. Reminders arrive at the planned minute, even when TaskTrail is closed.'
              : 'Off. Reminders still arrive when TaskTrail is closed, but Android may delay '
                  'them by a few minutes to save battery.'),
          trailing: exact == false
              ? TextButton(
                  onPressed: () => ref.read(localNotifierProvider).requestExactTimes(),
                  child: const Text('Allow'),
                )
              : null,
        ),
      ],
    );
  }
}
