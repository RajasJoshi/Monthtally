import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/billing.dart';
import 'package:monthtally/src/export/invoice_pdf.dart';
import 'package:monthtally/src/models.dart';

import 'helpers.dart';

/// A valid 1x1 PNG.
final tinyPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

void main() {
  InvoiceDocument doc({List<TimeEntry>? entries, Uint8List? signature, double tax = 0}) =>
      InvoiceDocument(
        title: 'TAX INVOICE',
        number: 'INV-000040',
        issueDate: DateTime(2026, 12, 3),
        dueDate: DateTime(2026, 12, 18),
        termsDays: 15,
        period: const Period(2026, 11),
        business: sampleBusiness(),
        client: sampleClient(tax: tax),
        entries: entries ?? sampleEntries('c'),
        signature: signature,
      );

  int pageCount(List<int> bytes) =>
      RegExp(r'/Type\s*/Page[^s]').allMatches(latin1.decode(bytes)).length;

  /// Text in the PDF, via pdftotext when it is installed.
  Future<String?> textOf(Uint8List bytes) async {
    final dir = await Directory.systemTemp.createTemp('inv_pdf');
    try {
      final f = File('${dir.path}/i.pdf')..writeAsBytesSync(bytes);
      // MONTHTALLY_PDFTOTEXT can name the program (CI does this on Windows).
      // UTF-8 both ways, so the rupee sign survives on Windows too.
      final tool = Platform.environment['MONTHTALLY_PDFTOTEXT'] ?? 'pdftotext';
      final r = await Process.run(tool, ['-layout', '-enc', 'UTF-8', f.path, '-'],
          stdoutEncoding: utf8);
      if (r.exitCode != 0) return _missing('pdftotext failed: ${r.stderr}');
      return (r.stdout as String).replaceAll('\r\n', '\n');
    } on ProcessException {
      return _missing('pdftotext not installed');
    } finally {
      await dir.delete(recursive: true);
    }
  }

  test('one A4 page with the invoice metadata and embedded Ubuntu font', () async {
    final bytes = await buildInvoicePdf(doc(), await testFonts(), compress: false);
    final raw = latin1.decode(bytes);
    expect(raw.startsWith('%PDF-'), isTrue);
    expect(pageCount(bytes), 1);
    expect(raw, contains('/Title(TAX INVOICE INV-000040)'));
    expect(raw, contains('/MediaBox[0 0 595.27559 841.88976]'));
    expect(raw, contains('Ubuntu'));
  });

  test('text matches the layout of your earlier invoice', () async {
    final text = await textOf(await buildInvoicePdf(doc(), await testFonts()));
    if (text == null) {
      markTestSkipped('pdftotext not installed');
      return;
    }
    for (final s in [
      'TAX INVOICE',
      'Invoice# INV-000040',
      'Balance Due',
      '₹5,040.00',
      'Sample Consultant',
      'Invoice Date :',
      '03/12/2026',
      'Terms :',
      'Net 15',
      'Due Date :',
      '18/12/2026',
      'Bill To',
      'Example Energy Pvt. Ltd.',
      'Subject :',
      'Software Development work done for November 2026',
      'Item & Description',
      'Sub Total',
      'Total',
      'Authorized Signature',
    ]) {
      expect(text, contains(s), reason: s);
    }
    expect(text, matches(RegExp(r'1\s+Software Development\s+10\.50\s+480\.00\s+5,040\.00')));
    expect(text, isNot(contains('GST')));
    expect(text.toLowerCase(), isNot(contains('zoho')));
  });

  test('tax line only when the client has a tax rate', () async {
    final text = await textOf(await buildInvoicePdf(doc(tax: 18), await testFonts()));
    if (text == null) {
      markTestSkipped('pdftotext not installed');
      return;
    }
    expect(text, contains('GST (18%)'));
    expect(text, contains('907.20'));
    expect(text, contains('₹5,947.20'));
  });

  test('signature image goes in only when given', () async {
    final without = latin1.decode(await buildInvoicePdf(doc(), await testFonts(), compress: false));
    final withSig = latin1.decode(
        await buildInvoicePdf(doc(signature: tinyPng), await testFonts(), compress: false));
    expect(without, isNot(contains('/Subtype/Image')));
    expect(withSig, contains('/Subtype/Image'));
  });

  test('the signature gets the same space as on your earlier invoice', () async {
    final raw = latin1.decode(
      await buildInvoicePdf(doc(signature: tinyPng), await testFonts(), compress: false),
    );
    // INV-000039 draws its 195 x 107 px signature at 146.25 x 80.25 pt; a
    // square image fits that box at 80.25 x 80.25.
    expect(signatureBoxWidth, 146.25);
    expect(signatureBoxHeight, 80.25);
    expect(raw, contains('80.25 0 0 80.25 0 0 cm'));
  });

  /// Word boxes from pdftotext -bbox: text, xMin, yMin, xMax.
  Future<List<(String, double, double, double)>?> boxesOf(Uint8List bytes) async {
    final dir = await Directory.systemTemp.createTemp('inv_bbox');
    try {
      final f = File('${dir.path}/i.pdf')..writeAsBytesSync(bytes);
      final tool = Platform.environment['MONTHTALLY_PDFTOTEXT'] ?? 'pdftotext';
      final r = await Process.run(tool, ['-bbox', f.path, '-'], stdoutEncoding: utf8);
      if (r.exitCode != 0) return _missingBoxes('pdftotext failed: ${r.stderr}');
      final re = RegExp(
        r'<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="[\d.]+">([^<]*)</word>',
      );
      return [
        for (final m in re.allMatches(r.stdout as String))
          (
            m.group(4)!,
            double.parse(m.group(1)!),
            double.parse(m.group(2)!),
            double.parse(m.group(3)!),
          ),
      ];
    } on ProcessException {
      return _missingBoxes('pdftotext not installed');
    } finally {
      await dir.delete(recursive: true);
    }
  }

  test('layout matches your earlier invoice INV-000039', () async {
    final boxes = await boxesOf(await buildInvoicePdf(doc(), await testFonts()));
    if (boxes == null) {
      markTestSkipped('pdftotext not installed');
      return;
    }
    // (word, which one, edge, x, yMin), in points from the top left. The x
    // values were measured on INV-000039 and the app's render matches them
    // to 0.1 pt; pdfplumber reports the same text tops for both files.
    // edge 'l' checks xMin (left-aligned text), 'r' checks xMax.
    const anchors = [
      ('TAX', 0, 'l', 45.6, 57.14),
      ('Invoice#', 0, 'l', 45.6, 88.92),
      ('Balance', 0, 'l', 45.6, 117.66),
      ('Invoice', 0, 'l', 46.35, 180.98),
      ('Terms', 0, 'l', 46.35, 200.03),
      ('Bill', 0, 'l', 529.22, 164.78),
      ('Subject', 0, 'l', 45.6, 265.13),
      ('#', 0, 'l', 57.0, 318.94),
      ('Item', 0, 'l', 78.83, 318.94),
      ('Qty', 0, 'r', 419.24, 313.17),
      ('(Hours)', 0, 'r', 419.21, 324.72),
      ('Rate', 0, 'r', 475.87, 318.94),
      ('Amount', 0, 'r', 553.09, 318.94),
      ('Sub', 0, 'l', 413.33, 374.01),
      ('Total', 1, 'r', 451.85, 399.39),
      ('Balance', 1, 'l', 398.59, 427.22),
      ('Authorized', 0, 'l', 45.6, 563.78),
    ];
    for (final (word, nth, edge, x, y) in anchors) {
      final hits = boxes.where((b) => b.$1 == word).toList();
      expect(hits.length, greaterThan(nth), reason: word);
      final b = hits[nth];
      expect(edge == 'l' ? b.$2 : b.$4, closeTo(x, 0.3), reason: '$word x');
      expect(b.$3, closeTo(y, 0.3), reason: '$word y');
    }
  });

  test('a month with many entries is still one line and one page', () async {
    final many = [
      for (var d = 1; d <= 30; d++)
        for (var k = 0; k < 3; k++)
          TimeEntry(clientId: 'c', date: DateTime(2026, 11, d), hours: 1.25),
    ];
    final bytes = await buildInvoicePdf(doc(entries: many), await testFonts(), compress: false);
    expect(pageCount(bytes), 1);
    final text = await textOf(bytes);
    if (text != null) expect(text, contains('112.50'));
  });
}

/// CI sets MONTHTALLY_REQUIRE_PDFTOTEXT so that a missing pdftotext fails the
/// run instead of quietly skipping the layout text checks.
String? _missing(String why) {
  if (Platform.environment['MONTHTALLY_REQUIRE_PDFTOTEXT'] == '1') {
    throw StateError('$why (MONTHTALLY_REQUIRE_PDFTOTEXT=1)');
  }
  return null;
}

List<(String, double, double, double)>? _missingBoxes(String why) {
  _missing(why);
  return null;
}
