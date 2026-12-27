import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../billing.dart';
import '../models.dart';

/// Same sheet name as the timesheets you used before.
const timesheetSheetName = 'Sheet1';
const timesheetColumns = ['Project', 'Date', 'User', 'Activity', 'Comment', 'Hours'];

/// Builds the Excel timesheet in your existing layout: one sheet, a header
/// row (Project, Date, User, Activity, Comment, Hours), one row per entry
/// by date, two empty rows, then the total hours under the Hours column.
///
/// Cells hold plain values, not formulas, so every viewer (and a preview
/// that doesn't calculate) shows the same total as the invoice.
///
/// The User column shows [userName] for your entries and the name in
/// [people] (person id to name) for anyone else's.
///
/// With [stamp], every part of the file gets that time instead of the clock,
/// so the same timesheet always gives the same bytes (issued invoices).
Uint8List buildTimesheetXlsx({
  required String userName,
  required List<TimeEntry> entries,
  Map<String, String> people = const {},
  DateTime? stamp,
}) {
  final excel = Excel.createExcel();
  final defaultName = excel.getDefaultSheet() ?? 'Sheet1';
  if (defaultName != timesheetSheetName) {
    excel.rename(defaultName, timesheetSheetName);
    excel.setDefaultSheet(timesheetSheetName);
  }
  final sheet = excel[timesheetSheetName];

  // Every cell is centred across and up-down: header, rows and total.
  CellStyle centred({bool bold = false, NumFormat? format}) => CellStyle(
        bold: bold,
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
        numberFormat: format ?? NumFormat.standard_0,
      );
  final header = centred(bold: true);
  final textStyle = centred();
  final dateStyle = centred(format: NumFormat.custom(formatCode: 'yyyy-mm-dd'));
  // General, so hours read 0.5, 2 and 105 as in your timesheet ("0.##"
  // would show a whole number as "2." in Excel).
  final hoursStyle = centred();
  final totalStyle = centred(bold: true);

  void put(int col, int row, CellValue? v, [CellStyle? style]) {
    sheet.updateCell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
      v,
      cellStyle: style,
    );
  }

  for (var c = 0; c < timesheetColumns.length; c++) {
    put(c, 0, TextCellValue(timesheetColumns[c]), header);
  }

  var row = 1;
  for (final e in sortByDate(entries)) {
    put(0, row, TextCellValue(e.project), textStyle);
    put(1, row, DateCellValue.fromDateTime(e.date), dateStyle);
    final name = e.personId.isEmpty ? userName : people[e.personId] ?? userName;
    put(2, row, TextCellValue(name), textStyle);
    put(3, row, TextCellValue(e.activity), textStyle);
    put(4, row, TextCellValue(e.description), textStyle);
    put(5, row, DoubleCellValue(e.hours), hoursStyle);
    row++;
  }

  // Two empty rows, then the total under Hours, as in your old timesheets.
  final total = entries.fold<int>(0, (s, e) => s + (e.hours * 100).round()) / 100;
  put(5, row + 2, DoubleCellValue(total), totalStyle);

  sheet.setColumnWidth(0, 14);
  sheet.setColumnWidth(1, 12);
  sheet.setColumnWidth(2, 10);
  sheet.setColumnWidth(3, 13);
  sheet.setColumnWidth(4, 62);
  sheet.setColumnWidth(5, 8);

  final bytes = excel.encode();
  if (bytes == null) {
    throw StateError('Could not build the timesheet file');
  }
  final out = Uint8List.fromList(bytes);
  return stamp == null ? out : stampZipTimes(out, stamp);
}

/// Sets the modification time of every entry of a zip file (an .xlsx is
/// one) to [when] in UTC, in both the local headers and the central directory.
/// Only those four bytes per header change.
Uint8List stampZipTimes(Uint8List zip, DateTime when) {
  final stamp = when.toUtc();
  final d = ByteData.sublistView(zip);
  final time = (stamp.hour << 11) | (stamp.minute << 5) | (stamp.second ~/ 2);
  final date = ((stamp.year - 1980).clamp(0, 127) << 9) | (stamp.month << 5) | stamp.day;
  // End of central directory: signature 0x06054b50, searched from the end.
  var eocd = -1;
  for (var i = zip.length - 22; i >= 0 && i >= zip.length - 22 - 0xFFFF; i--) {
    if (d.getUint32(i, Endian.little) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw const FormatException('Not a zip file');
  final count = d.getUint16(eocd + 10, Endian.little);
  var at = d.getUint32(eocd + 16, Endian.little);
  for (var n = 0; n < count; n++) {
    if (d.getUint32(at, Endian.little) != 0x02014b50) {
      throw const FormatException('Bad zip central directory');
    }
    d.setUint16(at + 12, time, Endian.little);
    d.setUint16(at + 14, date, Endian.little);
    final local = d.getUint32(at + 42, Endian.little);
    if (d.getUint32(local, Endian.little) != 0x04034b50) {
      throw const FormatException('Bad zip local header');
    }
    d.setUint16(local + 10, time, Endian.little);
    d.setUint16(local + 12, date, Endian.little);
    at += 46 +
        d.getUint16(at + 28, Endian.little) +
        d.getUint16(at + 30, Endian.little) +
        d.getUint16(at + 32, Endian.little);
  }
  return zip;
}

