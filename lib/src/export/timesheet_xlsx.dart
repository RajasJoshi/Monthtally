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
Uint8List buildTimesheetXlsx({
  required String userName,
  required List<TimeEntry> entries,
}) {
  final excel = Excel.createExcel();
  final defaultName = excel.getDefaultSheet() ?? 'Sheet1';
  if (defaultName != timesheetSheetName) {
    excel.rename(defaultName, timesheetSheetName);
    excel.setDefaultSheet(timesheetSheetName);
  }
  final sheet = excel[timesheetSheetName];

  final header = CellStyle(bold: true);
  final headerRight = header.copyWith(horizontalAlignVal: HorizontalAlign.Right);
  final dateStyle = CellStyle(numberFormat: NumFormat.custom(formatCode: 'yyyy-mm-dd'));
  // General, so hours read 0.5, 2 and 105 as in your timesheet ("0.##"
  // would show a whole number as "2." in Excel).
  final hoursStyle = CellStyle(numberFormat: NumFormat.standard_0);
  final totalStyle = CellStyle(bold: true, numberFormat: NumFormat.standard_0);

  void put(int col, int row, CellValue? v, [CellStyle? style]) {
    sheet.updateCell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
      v,
      cellStyle: style,
    );
  }

  for (var c = 0; c < timesheetColumns.length; c++) {
    put(c, 0, TextCellValue(timesheetColumns[c]), c == 5 ? headerRight : header);
  }

  var row = 1;
  for (final e in sortByDate(entries)) {
    put(0, row, TextCellValue(e.project));
    put(1, row, DateCellValue.fromDateTime(e.date), dateStyle);
    put(2, row, TextCellValue(userName));
    put(3, row, TextCellValue(e.activity));
    put(4, row, TextCellValue(e.description));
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
  return Uint8List.fromList(bytes);
}
