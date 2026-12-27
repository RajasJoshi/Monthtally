import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/export/timesheet_xlsx.dart';

import 'helpers.dart';

void main() {
  final bytes = buildTimesheetXlsx(userName: 'Sam', entries: sampleEntries('c'));
  final book = Excel.decodeBytes(bytes);
  final sheet = book[timesheetSheetName];

  Object? v(int col, int row) {
    final value =
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row)).value;
    return switch (value) {
      TextCellValue() => value.value.text,
      DoubleCellValue() => value.value,
      IntCellValue() => value.value.toDouble(),
      DateCellValue() => DateTime(value.year, value.month, value.day),
      null => null,
      _ => value.toString(),
    };
  }

  List<Object?> row(int r) => [for (var c = 0; c < 6; c++) v(c, r)];

  test('is an xlsx file with one sheet, Sheet1', () {
    expect(bytes.sublist(0, 2), [0x50, 0x4B]);
    expect(book.tables.keys, ['Sheet1']);
  });

  test('your header row', () {
    expect(row(0), ['Project', 'Date', 'User', 'Activity', 'Comment', 'Hours']);
  });

  test('one row per entry, by date, same-day order kept', () {
    expect(row(1), ['Beta', DateTime(2026, 11, 2), 'Sam', 'Support', 'Board debugging', 0.5]);
    expect(row(2), ['Beta', DateTime(2026, 11, 2), 'Sam', 'Development', 'Yocto build', 2.0]);
    expect(row(3), ['Alpha', DateTime(2026, 11, 3), 'Sam', 'Development', 'Kernel update', 7.5]);
    expect(row(4), ['Alpha', DateTime(2026, 11, 4), 'Sam', 'Meeting', 'Client meeting', 0.5]);
  });

  test('two empty rows, then the total under Hours', () {
    expect(row(5), everyElement(isNull));
    expect(row(6), everyElement(isNull));
    expect(row(7), [null, null, null, null, null, 10.5]);
    expect(sheet.maxRows, 8);
  });

  test('an empty month still has the header and a 0 total', () {
    final s = Excel.decodeBytes(buildTimesheetXlsx(userName: 'Sam', entries: const []))
        [timesheetSheetName];
    final total = s.cell(CellIndex.indexByString('F4')).value;
    expect(total is IntCellValue ? total.value : (total as DoubleCellValue).value, 0);
  });

  test('hours show as 0.5, 2 and 105, like your timesheet (General format)', () {
    final bytes = buildTimesheetXlsx(userName: 'Sam', entries: sampleEntries('c'));
    final sheet = Excel.decodeBytes(bytes)[timesheetSheetName];
    for (final row in [1, 2, 3, 4, sheet.maxRows - 1]) {
      final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: row));
      expect(cell.cellStyle?.numberFormat ?? NumFormat.standard_0, NumFormat.standard_0,
          reason: 'row ${row + 1}');
    }
  });

  test('every cell is centred, across and up-down', () {
    // The excel package doesn't read alignment back, so this reads the file's
    // XML: each cell with a value points (s="n") at a style that centres it.
    final zip = ZipDecoder()
        .decodeBytes(buildTimesheetXlsx(userName: 'Sam', entries: sampleEntries('c')));
    String part(String name) => utf8.decode(zip.findFile(name)!.content as List<int>);
    final xfs = RegExp(r'<cellXfs[^>]*>(.*?)</cellXfs>', dotAll: true)
        .firstMatch(part('xl/styles.xml'))!
        .group(1)!;
    final styles = RegExp(r'<xf\b[^>]*?(?:/>|>.*?</xf>)', dotAll: true)
        .allMatches(xfs)
        .map((m) => m.group(0)!)
        .toList();
    bool centred(int i) =>
        styles[i].contains('horizontal="center"') && styles[i].contains('vertical="center"');
    final cells = RegExp(r'<c r="([A-Z]+\d+)"([^>]*)>(.*?)</c>', dotAll: true)
        .allMatches(part('xl/worksheets/sheet1.xml'))
        .where((m) => m.group(3)!.contains('<v>') || m.group(3)!.contains('<is>'))
        .toList();
    expect(cells, hasLength(6 + 4 * 6 + 1), reason: 'header, four rows and the total');
    for (final m in cells) {
      final s = RegExp(r's="(\d+)"').firstMatch(m.group(2)!);
      expect(s, isNotNull, reason: '${m.group(1)} has no style');
      expect(centred(int.parse(s!.group(1)!)), isTrue, reason: '${m.group(1)} is not centred');
    }
  });
}
