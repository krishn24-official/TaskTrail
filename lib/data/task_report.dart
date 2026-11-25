import 'package:intl/intl.dart';

import '../core/format.dart';
import '../core/links.dart';
import 'database.dart';

/// One task with everything recorded for it, in time order.
class TaskReport {
  TaskReport(this.task, this.sessions, [this.linkedNotes = const []]);

  final Task task;
  final List<SessionReport> sessions;

  /// Notes from the Notes tab linked to this task (never password notes).
  final List<UserNote> linkedNotes;

  Duration get total => sessions.fold(Duration.zero, (sum, s) => sum + s.duration);
}

class SessionReport {
  SessionReport(this.session, this.notes);

  final Session session;
  final List<SessionNote> notes;

  /// Finished time only; a running session counts as zero until it stops.
  Duration get duration =>
      session.endedAt == null ? Duration.zero : session.endedAt!.difference(session.startedAt);
}


/// Rows for the combined CSV: each task, then its sessions, each followed
/// by the notes written during it.
List<List<Object?>> taskReportRows(List<TaskReport> reports) {
  final rows = <List<Object?>>[];
  for (final r in reports) {
    final t = r.task;
    final planned = t.plannedStart == null
        ? ''
        : t.plannedAllDay
        ? 'Planned ${DateFormat('yyyy-MM-dd').format(t.plannedStart!)} (all day)'
        : 'Planned ${formatStamp(t.plannedStart)}${t.plannedEnd == null ? '' : ' – ${formatStamp(t.plannedEnd)}'}';
    rows.add([
      t.title,
      'Task',
      formatStamp(t.createdAt),
      formatStamp(t.completedAt),
      formatClock(r.total),
      t.status == TaskStatus.done ? 'Done' : 'To do',
      [t.description, planned].where((s) => s.isNotEmpty).join(' | '),
    ]);
    for (var i = 0; i < r.sessions.length; i++) {
      final s = r.sessions[i];
      rows.add([
        t.title,
        'Session ${i + 1}',
        formatStamp(s.session.startedAt),
        formatStamp(s.session.endedAt),
        s.session.endedAt == null ? '' : formatClock(s.duration),
        s.session.endedAt == null ? 'Running' : '',
        s.session.pauseReason == null ? '' : 'Paused: ${s.session.pauseReason}',
      ]);
      for (final n in s.notes) {
        rows.add([
          t.title,
          'Note',
          formatStamp(n.createdAt),
          '',
          '+${formatClock(n.createdAt.difference(s.session.startedAt))}',
          '',
          n.body,
        ]);
      }
    }
    for (final n in r.linkedNotes) {
      rows.add([t.title, 'Linked ${_kind(n.kind)}', formatStamp(n.createdAt), '', '', '', _noteText(n)]);
    }
  }
  return rows;
}

String _kind(NoteKind k) => k == NoteKind.link ? 'link' : 'note';

/// Title, link and body of a note as one line of text.
String _noteText(UserNote n) =>
    [n.title, n.url, n.body.trim()].where((s) => s.isNotEmpty).join(' | ');

const taskReportHeader = [
  'Task',
  'Row',
  'Start / created',
  'End / completed',
  'Duration',
  'Status',
  'Details / note',
];

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

/// Escapes [s] and turns web addresses into clickable links, using the
/// same rules as the app (so www. links work and only http/https open).
String _textWithLinks(String s) {
  final out = StringBuffer();
  var last = 0;
  for (final l in findLinks(s)) {
    final uri = toWebUri(l.text);
    out.write(_esc(s.substring(last, l.start)));
    if (uri == null) {
      out.write(_esc(l.text));
    } else {
      out.write('<a href="${_esc(uri.toString())}" target="_blank" rel="noopener noreferrer">'
          '${_esc(l.text)}</a>');
    }
    last = l.end;
  }
  out.write(_esc(s.substring(last)));
  return out.toString().replaceAll('\n', '<br>');
}

/// A self-contained, printable HTML report. No scripts, no external files.
String taskReportHtml(List<TaskReport> reports, {required DateTime generated}) {
  final total = reports.fold(Duration.zero, (sum, r) => sum + r.total);
  final done = reports.where((r) => r.task.status == TaskStatus.done).length;
  final b = StringBuffer()
    ..writeln('<!doctype html><html lang="en"><head><meta charset="utf-8">')
    ..writeln('<meta name="viewport" content="width=device-width, initial-scale=1">')
    ..writeln('<title>TaskTrail report</title><style>$_css</style></head><body><main>')
    ..writeln('<header><h1>TaskTrail report</h1>')
    ..writeln('<p class="muted">Generated ${_esc(formatDate(generated))} at '
        '${_esc(formatTime(generated))}</p>')
    ..writeln('<div class="summary">'
        '<div><span>Tasks</span><b>${reports.length}</b></div>'
        '<div><span>Done</span><b>$done</b></div>'
        '<div><span>Time tracked</span><b>${_esc(formatShort(total))}</b></div>'
        '</div></header>');

  if (reports.isEmpty) b.writeln('<p class="muted">No tasks to show.</p>');

  for (final r in reports) {
    final t = r.task;
    final isDone = t.status == TaskStatus.done;
    b
      ..writeln('<section class="task">')
      ..writeln('<div class="task-head"><h2>${_esc(t.title)}</h2>'
          '<span class="badge ${isDone ? 'done' : ''}">${isDone ? 'Done' : 'To do'}</span>'
          '<span class="total">${_esc(formatShort(r.total))}</span></div>')
      ..write('<p class="meta">Created ${_esc(formatWhenLong(t.createdAt))}');
    if (t.plannedStart != null && t.plannedAllDay) {
      b.write(' · Planned ${_esc(formatDate(t.plannedStart!))} (all day)');
    } else if (t.plannedStart != null) {
      b.write(' · Planned ${_esc(formatWhenLong(t.plannedStart!))}');
      if (t.plannedEnd != null) b.write(' – ${_esc(formatWhenLong(t.plannedEnd!))}');
    }
    if (t.completedAt != null) b.write(' · Completed ${_esc(formatWhenLong(t.completedAt!))}');
    b.writeln('</p>');
    if (t.description.isNotEmpty) {
      b.writeln('<p class="desc">${_textWithLinks(t.description)}</p>');
    }
    if (r.sessions.isEmpty) {
      b.writeln('<p class="muted">No sessions recorded.</p>');
    }
    for (var i = 0; i < r.sessions.length; i++) {
      final s = r.sessions[i];
      final end = s.session.endedAt;
      b
        ..writeln('<div class="session">')
        ..writeln('<div class="session-head"><b>Session ${i + 1}</b>'
            '<span>${_esc(formatDate(s.session.startedAt))}, '
            '${_esc(formatTime(s.session.startedAt))} – ${end == null ? 'running' : _esc(formatTime(end))}</span>'
            '<span class="dur">${end == null ? '' : _esc(formatShort(s.duration))}</span></div>');
      if (s.session.pauseReason != null) {
        b.writeln('<p class="pause">Paused: ${_esc(s.session.pauseReason!)}</p>');
      }
      if (s.notes.isNotEmpty) {
        b.writeln('<ul class="notes">');
        for (final n in s.notes) {
          b.writeln('<li><span class="time">${_esc(formatTime(n.createdAt))}'
              '<small>+${_esc(formatClock(n.createdAt.difference(s.session.startedAt)))}</small></span>'
              '<span>${_textWithLinks(n.body)}</span></li>');
        }
        b.writeln('</ul>');
      }
      b.writeln('</div>');
    }
    if (r.linkedNotes.isNotEmpty) {
      b.writeln('<div class="linked"><b>Notes</b>');
      for (final n in r.linkedNotes) {
        b.writeln(_noteHtml(n));
      }
      b.writeln('</div>');
    }
    b.writeln('</section>');
  }
  b.writeln('</main></body></html>');
  return b.toString();
}

String _noteHtml(UserNote n, {String? taskTitle}) {
  final b = StringBuffer('<div class="note">')
    ..write('<div class="note-head"><b>${_esc(n.title.isEmpty ? 'Untitled' : n.title)}</b>'
        '<span class="badge">${n.kind == NoteKind.link ? 'Link' : 'Note'}</span>');
  if (taskTitle != null) b.write('<span class="muted">Task: ${_esc(taskTitle)}</span>');
  b.write('</div>');
  if (n.url.isNotEmpty) b.write('<p>${_textWithLinks(n.url)}</p>');
  if (n.body.trim().isNotEmpty) b.write('<p>${_textWithLinks(n.body.trim())}</p>');
  b.write('<p class="meta">Edited ${_esc(formatWhenLong(n.updatedAt))}</p></div>');
  return b.toString();
}

const myNotesHeader = ['Title', 'Type', 'Linked task', 'Created', 'Edited', 'Link', 'Note'];

/// Rows for my_notes.csv. Callers must leave out password notes.
List<List<Object?>> myNotesRows(List<UserNote> notes, Map<int, Task> tasks) => [
      for (final n in notes)
        [
          n.title,
          n.kind == NoteKind.link ? 'Link' : 'Note',
          n.taskId == null ? '' : tasks[n.taskId]?.title ?? '',
          formatStamp(n.createdAt),
          formatStamp(n.updatedAt),
          n.url,
          n.body.trim(),
        ],
    ];

/// my_notes.html: all text and link notes. Callers must leave out
/// password notes.
String myNotesHtml(List<UserNote> notes, Map<int, Task> tasks,
    {required DateTime generated, int hiddenPasswords = 0}) {
  final b = StringBuffer()
    ..writeln('<!doctype html><html lang="en"><head><meta charset="utf-8">')
    ..writeln('<meta name="viewport" content="width=device-width, initial-scale=1">')
    ..writeln('<title>TaskTrail notes</title><style>$_css</style></head><body><main>')
    ..writeln('<header><h1>My notes</h1>')
    ..writeln('<p class="muted">Generated ${_esc(formatDate(generated))} at '
        '${_esc(formatTime(generated))} · ${notes.length} notes'
        '${hiddenPasswords > 0 ? ' · $hiddenPasswords password notes not included' : ''}</p>'
        '</header>');
  if (notes.isEmpty) b.writeln('<p class="muted">No notes to show.</p>');
  for (final n in notes) {
    b.writeln('<section class="task">'
        '${_noteHtml(n, taskTitle: n.taskId == null ? null : tasks[n.taskId]?.title)}</section>');
  }
  b.writeln('</main></body></html>');
  return b.toString();
}

const _css = '''
:root{--bg:#f6f7f6;--card:#fff;--text:#1b1f1e;--muted:#5d6764;--line:#dfe4e2;--accent:#2e7d6b;--chip:#e3f1ec}
@media (prefers-color-scheme:dark){:root{--bg:#111514;--card:#1b2120;--text:#e3e8e6;--muted:#9aa5a1;--line:#2c3533;--accent:#6fd0b4;--chip:#21362f}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:15px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
main{max-width:860px;margin:0 auto;padding:32px 16px}h1{margin:0 0 4px;font-size:26px}h2{margin:0;font-size:19px}
.muted{color:var(--muted)}a{color:var(--accent);word-break:break-all}
.summary{display:flex;gap:12px;flex-wrap:wrap;margin:16px 0 24px}.summary div{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:10px 16px;min-width:120px}
.summary span{display:block;font-size:12px;color:var(--muted)}.summary b{font-size:20px}
.task{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:18px 20px;margin-bottom:18px;break-inside:avoid}
.task-head{display:flex;align-items:center;gap:10px;flex-wrap:wrap}.total{margin-left:auto;font-weight:600}
.badge{font-size:12px;padding:2px 10px;border-radius:99px;background:var(--line);color:var(--muted)}.badge.done{background:var(--chip);color:var(--accent)}
.meta{color:var(--muted);font-size:13px;margin:6px 0 0}.desc{margin:10px 0 0}
.session{border-left:3px solid var(--accent);margin:14px 0 0;padding:4px 0 4px 14px}
.session-head{display:flex;gap:12px;flex-wrap:wrap;align-items:baseline}.session-head span{color:var(--muted);font-size:14px}.dur{margin-left:auto;font-weight:600;color:var(--text)!important}
.pause{margin:4px 0 0;font-size:14px;color:var(--muted);font-style:italic}
.notes{list-style:none;margin:8px 0 0;padding:0}.notes li{display:flex;gap:14px;padding:6px 0;border-top:1px solid var(--line)}
.time{flex:none;width:84px;font-size:13px;color:var(--muted)}.time small{display:block;font-size:11px}
.linked{margin-top:16px}.linked .note{border-top:1px solid var(--line);padding-top:8px;margin-top:8px}
.note-head{display:flex;gap:10px;align-items:center;flex-wrap:wrap}.note p{margin:6px 0 0}
@media print{body{background:#fff;color:#000}.task,.summary div{border-color:#ccc}a{color:#000}}
''';
