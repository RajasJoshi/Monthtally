import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/analytics.dart';
import 'package:monthtally/src/app_controller.dart';
import 'package:monthtally/src/backups.dart';
import 'package:monthtally/src/billing.dart';
import 'package:monthtally/src/export/timesheet_xlsx.dart';
import 'package:monthtally/src/import/import_plan.dart';
import 'package:monthtally/src/import/invoice_import.dart';
import 'package:monthtally/src/import/pdf_text.dart';
import 'package:monthtally/src/import/timesheet_import.dart';
import 'package:monthtally/src/locking.dart';
import 'package:monthtally/src/models.dart';
import 'package:monthtally/src/store.dart';
import 'package:path/path.dart' as p;

import 'app_controller_test.dart' show FakeUploader;
import 'helpers.dart';

/// A small PDF laid out like a Zoho invoice: Type0 fonts with two-byte
/// codes and a ToUnicode map, a compressed content stream, text placed
/// with Tm. All names and amounts are made up.
Uint8List zohoStylePdf({
  String number = 'INV-000012',
  String date = '05/10/2025',
  String due = '20/10/2025',
  String billTo = 'Globex Systems',
  String subject = 'Software Development work done for September 2025',
  String qty = '25.00',
  String rate = '480.00',
  String amount = '12,000.00',
  bool compress = true,
}) {
  // Two-byte code = the character's own code point, as Identity-H with a
  // ToUnicode map usually works out for these fonts.
  String enc(String s) {
    final b = StringBuffer('(');
    for (final r in s.runes) {
      for (final byte in [r >> 8, r & 0xff]) {
        final ch = String.fromCharCode(byte);
        if (ch == '(' || ch == ')' || ch == r'\') {
          b.write('\\$ch');
        } else if (byte < 32 || byte > 126) {
          b.write('\\${byte.toRadixString(8).padLeft(3, '0')}');
        } else {
          b.write(ch);
        }
      }
    }
    return '$b)';
  }

  const h = 841.69;
  String at(double x, double top, String text, {String font = 'F1', double size = 9}) =>
      'BT /$font $size Tf 1 0 0 1 $x ${(h - top).toStringAsFixed(2)} Tm ${enc(text)}Tj ET\n';
  final content = StringBuffer()
    ..write('q 1 0 0 1 0 0 cm\n')
    ..write(at(508, 66, 'Sample Consultant', font: 'F2'))
    ..write(at(46, 83, 'TAX INVOICE', size: 20))
    ..write(at(46, 98, 'Invoice# $number'))
    ..write(at(46, 125, 'Balance Due'))
    ..write(at(46, 138, '₹$amount', font: 'F2'))
    ..write(at(529, 174, 'Bill To'))
    ..write(at(492, 185.7, billTo, font: 'F2'))
    ..write(at(46, 190.4, 'Invoice Date :'))
    ..write(at(174, 190.4, date))
    ..write(at(46, 209, 'Terms :'))
    ..write(at(174, 209, 'Net 15'))
    ..write(at(46, 228.5, 'Due Date :'))
    ..write(at(174, 228.5, due))
    ..write(at(46, 274.5, 'Subject :'))
    ..write(at(46, 291, subject))
    ..write(at(402, 322.5, 'Qty'))
    ..write(at(57, 328, '#'))
    ..write(at(79, 328, 'Item & Description'))
    ..write(at(455, 328, 'Rate'))
    ..write(at(516, 328, 'Amount'))
    ..write(at(386, 334, '(Hours)'))
    // A TJ array with kerning, as some generators write.
    ..write('BT /F1 9 Tf 1 0 0 1 58 ${(h - 356).toStringAsFixed(2)} Tm [${enc('1')}] TJ ET\n')
    ..write(at(79, 356, 'Software Development'))
    ..write(at(392, 356, qty))
    ..write(at(448, 356, rate))
    ..write(at(513, 356, amount))
    ..write(at(413, 382, 'Sub Total'))
    ..write(at(513, 382, amount))
    ..write(at(429, 408, 'Total', font: 'F2'))
    ..write(at(508, 408, '₹$amount', font: 'F2'))
    ..write(at(399, 435, 'Balance Due', font: 'F2'))
    ..write(at(508, 435, '₹$amount', font: 'F2'))
    ..write('Q\n');
  final raw = utf8.encode(content.toString());
  final body = compress ? ZLibEncoder().convert(raw) : raw;

  const cmap = '/CIDInit /ProcSet findresource begin 12 dict begin begincmap\n'
      '1 begincodespacerange <0000> <FFFF> endcodespacerange\n'
      '1 beginbfrange <0020> <007E> <0020> endbfrange\n'
      '1 beginbfchar <20B9> <20B9> endbfchar\n'
      'endcmap end end\n';

  final out = BytesBuilder()..add(latin1.encode('%PDF-1.5\n%\xe2\xe3\xcf\xd3\n'));
  final offsets = <int>[];
  void obj(int n, List<int> bytes) {
    offsets.add(out.length);
    out
      ..add(latin1.encode('$n 0 obj\n'))
      ..add(bytes)
      ..add(latin1.encode('\nendobj\n'));
  }

  List<int> stream(String dict, List<int> data) => [
        ...latin1.encode('<<$dict /Length ${data.length}>>\nstream\n'),
        ...data,
        ...latin1.encode('\nendstream'),
      ];

  obj(1, latin1.encode('<</Type /Catalog /Pages 2 0 R>>'));
  obj(2, latin1.encode('<</Type /Pages /Kids [3 0 R] /Count 1>>'));
  obj(3, latin1.encode('<</Type /Page /Parent 2 0 R /MediaBox [0 0 595.42 $h] '
      '/Resources <</Font <</F1 5 0 R /F2 6 0 R>>>> /Contents 4 0 R>>'));
  obj(4, stream(compress ? '/Filter /FlateDecode' : '', body));
  obj(5, latin1.encode('<</Type /Font /Subtype /Type0 /BaseFont /Ubuntu /Encoding /Identity-H '
      '/ToUnicode 7 0 R>>'));
  obj(6, latin1.encode('<</Type /Font /Subtype /Type0 /BaseFont /Ubuntu-Bold /Encoding /Identity-H '
      '/ToUnicode 7 0 R>>'));
  obj(7, stream('', latin1.encode(cmap)));
  final xref = out.length;
  out.add(latin1.encode('xref\n0 8\n0000000000 65535 f \n'));
  for (final o in offsets) {
    out.add(latin1.encode('${o.toString().padLeft(10, '0')} 00000 n \n'));
  }
  out.add(latin1.encode('trailer\n<</Size 8 /Root 1 0 R>>\nstartxref\n$xref\n%%EOF\n'));
  return out.takeBytes();
}

/// An old timesheet with a title row, columns in another order, dates
/// written three ways, "7:30" hours, a bad row and a total row.
Uint8List oldTimesheet() {
  final book = Excel.createExcel();
  final s = book['Sheet1'];
  s.appendRow([TextCellValue('Globex timesheet, September 2025')]);
  s.appendRow([
    TextCellValue('Date'), TextCellValue('Project'), TextCellValue('Task'),
    TextCellValue('Name'), TextCellValue('Description'), TextCellValue('Hrs'),
  ]);
  s.appendRow([
    DateCellValue(year: 2025, month: 9, day: 1), TextCellValue('Portal'),
    TextCellValue('Development'), TextCellValue('Sample Consultant'),
    TextCellValue('Login page'), DoubleCellValue(7.5),
  ]);
  s.appendRow([
    TextCellValue('02/09/2025'), TextCellValue('Portal'), TextCellValue('Meeting'),
    TextCellValue('Sample'), TextCellValue('Weekly call'), TextCellValue('0:30'),
  ]);
  s.appendRow([
    IntCellValue(45903), TextCellValue('Reports'), TextCellValue('Code review'),
    TextCellValue('Dana Lee'), TextCellValue('Review'), IntCellValue(2),
  ]);
  s.appendRow([
    TextCellValue('someday'), TextCellValue('Portal'), TextCellValue('Development'),
    TextCellValue('Sample Consultant'), TextCellValue('?'), DoubleCellValue(1),
  ]);
  s.appendRow([]);
  s.appendRow([null, null, null, null, null, DoubleCellValue(11)]);
  return Uint8List.fromList(book.save()!);
}

void main() {
  group('dates written as text', () {
    test('day first unless it can\'t be', () {
      expect(parseLooseDate('03/11/2026'), DateTime(2026, 11, 3));
      expect(parseLooseDate('11/23/2026'), DateTime(2026, 11, 23));
      expect(parseLooseDate('2026-11-03'), DateTime(2026, 11, 3));
      expect(parseLooseDate('3 Nov 2026'), DateTime(2026, 11, 3));
      expect(parseLooseDate('03-Nov-26'), DateTime(2026, 11, 3));
      expect(parseLooseDate('November 3, 2026'), DateTime(2026, 11, 3));
      expect(parseLooseDate('31/02/2026'), isNull);
      expect(parseLooseDate('Weekly call'), isNull);
    });
  });

  group('Excel timesheets', () {
    test('an older layout: header below a title, other column names', () {
      final read = readTimesheetXlsx(oldTimesheet());
      expect(read.rows.map((r) => r.date), [
        DateTime(2025, 9, 1),
        DateTime(2025, 9, 2),
        DateTime(2025, 9, 3),
      ]);
      expect(read.rows.map((r) => r.hours), [7.5, 0.5, 2]);
      expect(read.rows.map((r) => r.user), ['Sample Consultant', 'Sample', 'Dana Lee']);
      expect(read.rows.first.project, 'Portal');
      expect(read.rows.first.activity, 'Development');
      expect(read.rows.first.comment, 'Login page');
      expect(read.rows.first.row, 3, reason: 'Excel row numbers');
      expect(read.warnings, ['Row 6: "someday" isn\'t a date, left out.']);
      expect(read.periods, [const Period(2025, 9)]);
    });

    test('reads back Monthtally\'s own export', () {
      final bytes = buildTimesheetXlsx(
          userName: 'Sample Consultant', entries: sampleEntries(sampleClient().id));
      final read = readTimesheetXlsx(bytes);
      expect(read.rows, hasLength(4));
      expect(read.totalHours, 10.5);
      expect(read.users.toSet(), {'Sample Consultant'});
      expect(read.rows.map((r) => r.comment).toSet(),
          {'Kernel update', 'Board debugging', 'Yocto build', 'Client meeting'});
    });

    test('a workbook with no timesheet says so', () {
      final book = Excel.createExcel();
      book['Sheet1'].appendRow([TextCellValue('Shopping'), TextCellValue('Price')]);
      expect(() => readTimesheetXlsx(Uint8List.fromList(book.save()!)),
          throwsA(isA<TimesheetImportException>()));
      expect(() => readTimesheetXlsx(Uint8List.fromList([1, 2, 3])),
          throwsA(isA<TimesheetImportException>()));
    });
  });

  group('invoice PDFs', () {
    test('text and where it sits, from two-byte fonts in a compressed stream', () {
      for (final compress in [true, false]) {
        final lines = pdfLines(readPdfText(zohoStylePdf(compress: compress)));
        final texts = lines.map((l) => l.text).toList();
        expect(texts, contains('Invoice# INV-000012'));
        expect(texts, contains('Total  ₹12,000.00'));
        final billTo = lines.indexWhere((l) => l.text == 'Bill To');
        expect(lines[billTo + 1].runs.first.text, 'Globex Systems');
        expect(lines[billTo + 1].runs.first.x, closeTo(492, 0.01));
      }
    });

    test('a Zoho-style invoice', () {
      final r = readInvoicePdf(zohoStylePdf(), fileName: 'whatever.pdf');
      expect(r.number, 'INV-000012');
      expect(r.issueDate, DateTime(2025, 10, 5));
      expect(r.dueDate, DateTime(2025, 10, 20));
      expect(r.billTo, 'Globex Systems');
      expect(r.period, const Period(2025, 9));
      expect(r.total, 12000);
      expect(r.currency, 'INR');
      expect(r.hours, 25);
      expect(r.looksLikeCreditNote, isFalse);
      expect(r.warnings, isEmpty);
    });

    test('no subject: the month before the invoice date', () {
      final r = readInvoicePdf(zohoStylePdf(subject: 'Thanks'));
      expect(r.period, const Period(2025, 9));
      expect(r.warnings, ['Month taken as the one before the invoice date.']);
    });

    test('not a PDF, or no text: the number from the file name', () {
      final r = readInvoicePdf(Uint8List.fromList(utf8.encode('hello')), fileName: 'INV-000007.pdf');
      expect(r.number, 'INV-000007');
      expect(r.total, isNull);
      expect(r.warnings.single, contains('couldn\'t be read'));
      expect(numberFromFileName('Invoice INV_000021 final.pdf'), 'INV-000021');
    });
  });

  group('importing', () {
    late Directory dir;
    late File data;
    final now = DateTime(2026, 12, 31, 9);

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('mt_import');
      data = File(p.join(dir.path, 'monthtally_data.json'));
    });
    tearDown(() async => dir.delete(recursive: true));

    AppController controller({FakeUploader? up}) => AppController(
          store: JsonFileStore(data),
          backups: Backups(data, clock: () => now),
          defaultOutputDir: p.join(dir.path, 'Invoices'),
          fontLoader: testFonts,
          uploaderFactory: (_) => up ?? FakeUploader(),
          clock: () => now,
        );

    Future<AppController> ready({FakeUploader? up}) async {
      final c = controller(up: up);
      await c.load();
      c.settings
        ..business = sampleBusiness()
        ..nextInvoiceNumber = 12;
      await c.saveClient(Client(id: 'g', name: 'Globex Systems', hourlyRate: 480, projects: ['Portal']));
      await c.saveClient(sampleClient());
      final dana = Person(id: 'dana', name: 'Dana Lee');
      await c.savePerson(dana);
      return c;
    }

    String write(String name, List<int> bytes) {
      final f = File(p.join(dir.path, 'old', name))..createSync(recursive: true);
      f.writeAsBytesSync(bytes);
      return f.path;
    }

    test('a timesheet: guesses, adds hours, and skips them the second time', () async {
      final c = await ready();
      final path = write('Timesheet_September_2025.xlsx', oldTimesheet());
      final t = await c.readTimesheetForImport(path);
      expect(t.clientId, 'g', reason: 'its Portal project');
      expect(t.people, {'Sample Consultant': '', 'Sample': '', 'Dana Lee': 'dana'});
      expect(c.importDuplicates(t), 0);

      t.people['Sample'] = '${newPersonPrefix}Sam Helper';
      final s = await c.applyImport([t], []);
      expect(s.entries, 3);
      expect(s.newPeople, ['Sam Helper']);
      expect(s.newProjects, ['Reports']);
      expect(s.newActivities, ['Code review']);
      final sam = c.settings.people.firstWhere((x) => x.name == 'Sam Helper');
      expect(c.entriesFor('g', const Period(2025, 9)).map((e) => e.personId), ['', sam.id, 'dana']);
      expect(c.clientById('g')!.projects, ['Portal', 'Reports']);
      expect((await c.backups!.list()), isNotEmpty, reason: 'backed up first');

      // The same file again: everything is already there.
      final again = await c.readTimesheetForImport(path);
      again.people['Sample'] = sam.id;
      expect(c.importDuplicates(again), 3);
      final s2 = await c.applyImport([again], []);
      expect(s2.entries, 0);
      expect(s2.duplicates, 3);
      expect(s2.text, '3 already there, skipped.');
      expect(c.data.entries, hasLength(3));
    });

    test('rows left out in the preview are not added', () async {
      final c = await ready();
      final t = await c.readTimesheetForImport(write('t.xlsx', oldTimesheet()));
      t.skipRows.add(5);
      final s = await c.applyImport([t], []);
      expect(s.entries, 2);
      expect(c.settings.people.map((x) => x.name), ['Dana Lee']);
    });

    test('a timesheet needs a client', () async {
      final c = await ready();
      final t = await c.readTimesheetForImport(write('t.xlsx', oldTimesheet()))..clientId = null;
      expect(() => c.applyImport([t], []), throwsStateError);
      expect(c.data.entries, isEmpty);
    });

    test('an invoice: a locked record with its PDF, counted, never renumbered', () async {
      final up = FakeUploader();
      final c = await ready(up: up);
      final pdf = zohoStylePdf();
      final i = await c.readInvoiceForImport(write('INV-000012.pdf', pdf));
      expect(i.clientId, 'g');
      expect(i.include, isTrue);
      expect(c.invoiceProblems(i), isEmpty);

      final s = await c.applyImport([], [i]);
      expect(s.invoices, 1);
      final r = c.invoiceByNumber('INV-000012')!;
      expect(r.imported, isTrue);
      expect(r.isIssued, isTrue);
      expect(r.snapshot, isNull);
      expect(r.importedFrom, 'INV-000012.pdf');
      expect(r.invoicePath,
          p.join(dir.path, 'Invoices', 'Globex-Systems', '2025-09', 'INV-000012.pdf'));
      expect(File(r.invoicePath).readAsBytesSync(), pdf);
      expect(r.pdfSha256, sha256Hex(pdf));
      expect((r.year, r.month, r.total, r.currency), (2025, 9, 12000.0, 'INR'));

      // The number is used: the next new invoice skips it.
      expect(c.previewInvoice('client1', const Period(2026, 11)).number, 'INV-000013');

      // Locked: no credit note, nothing to make again, no new invoice for the month.
      expect(() => c.creditNote(r), throwsStateError);
      expect(() => c.restoreFiles(r), throwsStateError);
      await c.saveEntry(TimeEntry(clientId: 'g', date: DateTime(2025, 9, 1), hours: 25));
      expect(() => c.generate('g', const Period(2025, 9)), throwsStateError);
      expect(c.hoursChangedSinceIssue(r), isNull);
      final files = await c.checkFiles(r);
      expect((files.pdf, files.timesheet), (FileCheck.ok, FileCheck.ok));

      // Uploads only its PDF.
      final result = await c.upload(r);
      expect(result.ok, isTrue);
      expect(up.uploads.single.$1, [r.invoicePath]);

      // Counted in Analytics.
      final a = Analytics.compute(
          c.data, const AnalyticsFilter(from: Period(2025, 9), to: Period(2025, 9)));
      expect(a.invoiced, {'INR': 12000.0});

      // Kept as imported in the data file.
      final saved = await JsonFileStore(data).load();
      expect(saved.invoices.single.imported, isTrue);
      expect(jsonDecode(data.readAsStringSync())['formatVersion'], 4);
    });

    test('the same invoice twice, or a month already invoiced', () async {
      final c = await ready();
      final i = await c.readInvoiceForImport(write('a.pdf', zohoStylePdf()));
      await c.applyImport([], [i]);
      final again = await c.readInvoiceForImport(write('b.pdf', zohoStylePdf()));
      expect(again.include, isFalse);
      expect(c.invoiceProblems(again), ['INV-000012 is already in Monthtally.']);
      expect(() => c.applyImport([], [again..include = true]), throwsStateError);

      final other = await c.readInvoiceForImport(write('c.pdf', zohoStylePdf(number: 'INV-000011')));
      expect(c.invoiceProblems(other), isEmpty);
      expect(c.invoiceWarnings(other), contains('September 2025 already has INV-000012 for this client.'));
      expect(other.include, isFalse, reason: 'left unticked until you look');
    });

    test('a different file already at the path is kept', () async {
      final c = await ready();
      final target = File(p.join(dir.path, 'Invoices', 'Globex-Systems', '2025-09', 'INV-000012.pdf'))
        ..createSync(recursive: true)
        ..writeAsStringSync('mine');
      final i = await c.readInvoiceForImport(write('x.pdf', zohoStylePdf()));
      await c.applyImport([], [i]);
      expect(target.readAsStringSync(), 'mine');
      expect(p.basename(c.invoiceByNumber('INV-000012')!.invoicePath), 'INV-000012 (imported).pdf');
    });

    test('values fixed in the preview are what is saved', () async {
      final c = await ready();
      final i = await c.readInvoiceForImport(write('scan.pdf', utf8.encode('%PDF-1.4\n%%EOF')));
      expect(i.number, '');
      expect(c.invoiceProblems(i), contains('It needs an invoice number.'));
      i
        ..number = 'INV-000003'
        ..clientId = 'client1'
        ..period = const Period(2024, 2)
        ..issueDate = DateTime(2024, 3, 1)
        ..total = 9600
        ..currency = 'INR'
        ..include = true;
      expect(c.invoiceProblems(i), isEmpty);
      await c.applyImport([], [i]);
      final r = c.invoiceByNumber('INV-000003')!;
      expect(r.dueDate, DateTime(2024, 3, 16), reason: 'payment terms from Settings');
      expect(r.clientId, 'client1');
    });

    test('an older data file moves to format 4 and keeps a .v3 copy', () async {
      data.writeAsStringSync(jsonEncode({'formatVersion': 3, 'clients': [], 'entries': [], 'invoices': []}));
      final c = controller();
      await c.load(backUp: false);
      expect(c.loadError, isNull);
      expect(File('${data.path}.v3').existsSync(), isTrue);
      expect(jsonDecode(data.readAsStringSync())['formatVersion'], 4);
      expect(c.startupNotice, isNull);
    });
  });
}
