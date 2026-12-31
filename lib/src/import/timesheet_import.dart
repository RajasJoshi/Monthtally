import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../billing.dart';

/// One row read from an old Excel timesheet.
class ImportedRow {
  ImportedRow({
    required this.row,
    required this.date,
    required this.hours,
    this.project = '',
    this.user = '',
    this.activity = '',
    this.comment = '',
  });

  /// The row number in the sheet, counting from 1 as Excel does.
  final int row;
  final DateTime date;
  final double hours;
  final String project;
  final String user;
  final String activity;
  final String comment;
}

/// What was read from one timesheet file.
class TimesheetRead {
  TimesheetRead({required this.sheet, required this.rows, required this.warnings});
  final String sheet;
  final List<ImportedRow> rows;

  /// Rows that were left out, and why (e.g. "Row 7: no hours").
  final List<String> warnings;

  /// The months the rows fall in, oldest first.
  List<Period> get periods {
    final set = {for (final r in rows) Period.of(r.date)};
    return set.toList()..sort();
  }

  List<String> get users => {for (final r in rows) r.user}.toList();
  double get totalHours => rows.fold(0.0, (s, r) => s + r.hours);
}

class TimesheetImportException implements Exception {
  TimesheetImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The names a column may have, lower case. The first header row with at
/// least a date and an hours column is used.
const _columnNames = {
  'project': ['project', 'projects', 'project name'],
  'date': ['date', 'day', 'work date'],
  'user': ['user', 'person', 'name', 'employee', 'who', 'resource', 'consultant'],
  'activity': ['activity', 'task', 'type', 'activity type', 'category', 'work type'],
  'comment': ['comment', 'comments', 'description', 'notes', 'note', 'details', 'work done'],
  'hours': ['hours', 'hrs', 'hour', 'time', 'duration', 'time spent', 'hours worked'],
};

String _norm(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[()\[\]:.*]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Reads an Excel timesheet in the same layout as Monthtally's own (Project,
/// Date, User, Activity, Comment, Hours, in any order, with the header in
/// one of the first ten rows). Rows with no date, like the total, are
/// skipped.
TimesheetRead readTimesheetXlsx(Uint8List bytes) {
  final Excel book;
  try {
    book = Excel.decodeBytes(bytes);
  } catch (e) {
    throw TimesheetImportException('This file can\'t be read as an Excel workbook ($e).');
  }
  for (final name in book.tables.keys) {
    final sheet = book.tables[name]!;
    final rows = sheet.rows;
    for (var h = 0; h < rows.length && h < 10; h++) {
      final cols = <String, int>{};
      for (var c = 0; c < rows[h].length; c++) {
        final v = rows[h][c]?.value;
        if (v == null) continue;
        final text = _norm(_text(v));
        _columnNames.forEach((key, names) {
          if (!cols.containsKey(key) && names.contains(text)) cols[key] = c;
        });
      }
      if (!cols.containsKey('date') || !cols.containsKey('hours')) continue;
      return _readRows(name, rows, h, cols);
    }
  }
  throw TimesheetImportException(
      'No timesheet found: no sheet has a header row with Date and Hours columns '
      'in its first ten rows.');
}

TimesheetRead _readRows(String name, List<List<Data?>> rows, int header, Map<String, int> cols) {
  final out = <ImportedRow>[];
  final warnings = <String>[];
  String text(List<Data?> row, String key) {
    final c = cols[key];
    if (c == null || c >= row.length) return '';
    final v = row[c]?.value;
    return v == null ? '' : _text(v).trim();
  }

  CellValue? value(List<Data?> row, String key) {
    final c = cols[key]!;
    return c < row.length ? row[c]?.value : null;
  }

  for (var r = header + 1; r < rows.length; r++) {
    final row = rows[r];
    final excelRow = r + 1;
    final dateCell = value(row, 'date');
    final hoursCell = value(row, 'hours');
    final others = ['project', 'user', 'activity', 'comment'].map((k) => text(row, k));
    if (dateCell == null || _text(dateCell).trim().isEmpty) {
      // A total row or an empty row.
      if (hoursCell != null && others.any((t) => t.isNotEmpty)) {
        warnings.add('Row $excelRow: no date, left out.');
      }
      continue;
    }
    final date = _date(dateCell);
    if (date == null) {
      warnings.add('Row $excelRow: "${_text(dateCell)}" isn\'t a date, left out.');
      continue;
    }
    final hours = hoursCell == null ? null : _hours(hoursCell);
    if (hours == null) {
      warnings.add('Row $excelRow: no hours, left out.');
      continue;
    }
    if (hours <= 0 || hours > 24) {
      warnings.add('Row $excelRow: ${_text(hoursCell!)} hours, left out.');
      continue;
    }
    out.add(ImportedRow(
      row: excelRow,
      date: date,
      hours: round2(hours),
      project: text(row, 'project'),
      user: text(row, 'user'),
      activity: text(row, 'activity'),
      comment: text(row, 'comment'),
    ));
  }
  if (out.isEmpty) {
    throw TimesheetImportException(
        'The sheet "$name" has a header but no rows with a date and hours.');
  }
  return TimesheetRead(sheet: name, rows: out, warnings: warnings);
}

String _text(CellValue v) => switch (v) {
      TextCellValue() => v.value.toString(),
      IntCellValue() => '${v.value}',
      DoubleCellValue() => '${v.value}',
      BoolCellValue() => '${v.value}',
      DateCellValue() => '${v.year}-${v.month}-${v.day}',
      DateTimeCellValue() => '${v.year}-${v.month}-${v.day}',
      TimeCellValue() => '${v.hour}:${v.minute}',
      FormulaCellValue() => '',
    };

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

DateTime? _valid(int y, int m, int d) {
  if (y < 100) y += 2000;
  if (m < 1 || m > 12 || d < 1 || d > 31 || y < 1990 || y > 2100) return null;
  final t = DateTime(y, m, d);
  return t.month == m ? t : null;
}

/// A date from a date cell, an Excel day number or text such as 03/11/2026
/// (day first, as in India and the UK, unless the day can't be a month),
/// 2026-11-03, 3 Nov 2026 or 03-Nov-26.
DateTime? _date(CellValue v) {
  switch (v) {
    case DateCellValue():
      return _valid(v.year, v.month, v.day);
    case DateTimeCellValue():
      return _valid(v.year, v.month, v.day);
    case IntCellValue():
      return _serial(v.value.toDouble());
    case DoubleCellValue():
      return _serial(v.value);
    case TextCellValue():
      return parseLooseDate(v.value.toString());
    default:
      return null;
  }
}

DateTime? _serial(double n) {
  // Excel's day 1 is 1 Jan 1900, with the 1900 leap-year mistake; day
  // numbers from 1990 to 2100 are about 32874 to 73051.
  if (n < 32874 || n > 73051) return null;
  final t = DateTime.utc(1899, 12, 30).add(Duration(days: n.floor()));
  return DateTime(t.year, t.month, t.day);
}

/// Reads a date written as text; null when it isn't one.
DateTime? parseLooseDate(String s) {
  s = s.trim();
  var m = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})').firstMatch(s);
  if (m != null) return _valid(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  m = RegExp(r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})$').firstMatch(s);
  if (m != null) {
    final a = int.parse(m[1]!), b = int.parse(m[2]!), y = int.parse(m[3]!);
    return b > 12 ? _valid(y, a, b) : _valid(y, b, a);
  }
  m = RegExp(r'^(\d{1,2})[-/ .]+([A-Za-z]{3,})[-/ .,]+(\d{2,4})$').firstMatch(s);
  if (m != null) {
    final mon = _months[m[2]!.substring(0, 3).toLowerCase()];
    return mon == null ? null : _valid(int.parse(m[3]!), mon, int.parse(m[1]!));
  }
  m = RegExp(r'^([A-Za-z]{3,})[ .]+(\d{1,2}),?\s+(\d{2,4})$').firstMatch(s);
  if (m != null) {
    final mon = _months[m[1]!.substring(0, 3).toLowerCase()];
    return mon == null ? null : _valid(int.parse(m[3]!), mon, int.parse(m[2]!));
  }
  return null;
}

/// Hours from a number, a time cell (7:30) or text such as "7.5", "7,5",
/// "7:30" or "7.5 h".
double? _hours(CellValue v) {
  switch (v) {
    case IntCellValue():
      return v.value.toDouble();
    case DoubleCellValue():
      return v.value;
    case TimeCellValue():
      return v.hour + v.minute / 60 + v.second / 3600;
    case TextCellValue():
      final s = v.value.toString().trim().toLowerCase();
      final hm = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s);
      if (hm != null) return int.parse(hm[1]!) + int.parse(hm[2]!) / 60;
      final n = RegExp(r'^(\d+(?:[.,]\d+)?)\s*(h|hr|hrs|hours?)?$').firstMatch(s);
      return n == null ? null : double.parse(n[1]!.replaceAll(',', '.'));
    default:
      return null;
  }
}
