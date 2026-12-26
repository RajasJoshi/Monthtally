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
