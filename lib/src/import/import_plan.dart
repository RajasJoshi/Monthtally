import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../billing.dart';
import '../models.dart';
import 'invoice_import.dart';
import 'timesheet_import.dart';

/// Who a name in an old timesheet's User column becomes: you (empty), an
/// existing person (their id), or a new person (`new:` and the name).
const newPersonPrefix = 'new:';

/// One old Excel timesheet, read and waiting in the preview.
class TimesheetImport {
  TimesheetImport({required this.path, required this.read, this.clientId, required this.people});

  final String path;
  final TimesheetRead read;

  /// The client the hours are for. Null until picked.
  String? clientId;

  /// For each name in the User column, who it becomes (see [newPersonPrefix]).
  final Map<String, String> people;

  bool include = true;

  /// Rows (by [ImportedRow.row]) left out in the preview.
  final skipRows = <int>{};

  Iterable<ImportedRow> get rows => read.rows.where((r) => !skipRows.contains(r.row));

  String get fileName => p.basename(path);
}

/// One old invoice PDF, read and waiting in the preview. The fields start
/// as read from the PDF and can be corrected before saving.
class InvoiceImport {
  InvoiceImport({required this.path, required this.bytes, required this.read})
      : number = read.number,
        issueDate = read.issueDate,
        dueDate = read.dueDate,
        period = read.period,
        total = read.total,
        currency = read.currency;

  final String path;
  final Uint8List bytes;
  final InvoiceRead read;

  String number;
  String? clientId;
  Period? period;
  DateTime? issueDate;
  DateTime? dueDate;
  String currency;
  double? total;
  bool include = true;

  String get fileName => p.basename(path);
}

/// What an import did.
class ImportSummary {
  int entries = 0;
  int duplicates = 0;
  int invoices = 0;
  final newPeople = <String>[];
  final newProjects = <String>[];
  final newActivities = <String>[];
  final notes = <String>[];

  String get text {
    final parts = <String>[
      if (entries > 0 || duplicates == 0) '$entries hour ${entries == 1 ? 'entry' : 'entries'} added',
      if (duplicates > 0) '$duplicates already there, skipped',
      if (invoices > 0) '$invoices ${invoices == 1 ? 'invoice' : 'invoices'} added, locked',
      if (newPeople.isNotEmpty) 'new people: ${newPeople.join(', ')}',
      if (newProjects.isNotEmpty) 'new projects: ${newProjects.join(', ')}',
      if (newActivities.isNotEmpty) 'new activities: ${newActivities.join(', ')}',
    ];
    final s = parts.join('; ');
    return '${s[0].toUpperCase()}${s.substring(1)}.${notes.isEmpty ? '' : ' ${notes.join(' ')}'}';
  }
}

String _lc(String s) => s.trim().toLowerCase();

/// Who a User-column name most likely is: you when it is your timesheet
/// name, your business name or its first word (or empty), else a person
/// with that name, else a new person.
String guessPerson(Settings s, String user) {
  final u = _lc(user);
  if (u.isEmpty) return '';
  final mine = {
    _lc(s.userNameForTimesheet),
    _lc(s.timesheetUserName),
    _lc(s.business.name),
  }..remove('');
  if (mine.contains(u) || mine.any((m) => m.split(' ').first == u)) return '';
  for (final x in s.people) {
    if (_lc(x.name) == u) return x.id;
  }
  return '$newPersonPrefix${user.trim()}';
}

/// The client whose projects match the timesheet's best, or whose name
/// a project names; the only client when there is one. Null when unsure.
String? guessClientForTimesheet(List<Client> clients, TimesheetRead read) {
  final active = clients.where((c) => !c.archived).toList();
  final projects = {for (final r in read.rows) _lc(r.project)}..remove('');
  String? best;
  var bestScore = 0;
  for (final c in active) {
    final names = {for (final x in c.projects) _lc(x)};
    final first = _lc(c.name).split(' ').first;
    var score = 0;
    for (final x in projects) {
      if (names.contains(x)) {
        score += 2;
      } else if (first.length >= 3 && (x.contains(first) || _lc(c.name).contains(x))) {
        score += 1;
      }
    }
    if (score > bestScore) {
      bestScore = score;
      best = c.id;
    }
  }
  if (best != null) return best;
  return active.length == 1 ? active.single.id : null;
}

/// The client an invoice's "Bill To" name is, if any.
String? guessClientByName(List<Client> clients, String billTo) {
  final b = _lc(billTo);
  if (b.isEmpty) return null;
  for (final c in clients) {
    if (_lc(c.name) == b) return c.id;
  }
  for (final c in clients) {
    final n = _lc(c.name);
    if (n.isNotEmpty && (b.contains(n) || n.contains(b))) return c.id;
  }
  return null;
}

/// What makes two hour entries the same, for spotting a month imported
/// twice: client, date, person, project, activity, comment and hours.
String entryKey(String clientId, DateTime date, String personId, String project,
        String activity, String comment, double hours) =>
    [clientId, dateToJson(date), personId, _lc(project), _lc(activity), comment.trim(),
            (hours * 100).round()]
        .join('\u0000');

String keyOf(TimeEntry e) =>
    entryKey(e.clientId, e.date, e.personId, e.project, e.activity, e.description, e.hours);

/// How many of each entry there are, so that a row matches at most one
/// existing entry (two identical meetings on one day both stay).
Map<String, int> countEntries(Iterable<TimeEntry> entries) {
  final out = <String, int>{};
  for (final e in entries) {
    final k = keyOf(e);
    out[k] = (out[k] ?? 0) + 1;
  }
  return out;
}

/// The person id a choice stands for, with new people looked up by name in
/// [created] (filled in when they are added).
String personIdFor(String choice, Map<String, String> created) =>
    choice.startsWith(newPersonPrefix)
        ? created[_lc(choice.substring(newPersonPrefix.length))] ?? choice
        : choice;
