import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../billing.dart';
import '../models.dart';

/// The Ubuntu font in three weights, bundled so the ₹ sign prints the same
/// on every computer (the PDF base fonts have no ₹).
class InvoiceFonts {
  InvoiceFonts({required this.regular, required this.bold, required this.light});
  final ByteData regular;
  final ByteData bold;
  final ByteData light;
}

class InvoiceDocument {
  InvoiceDocument({
    required this.title,
    required this.number,
    required this.issueDate,
    required this.dueDate,
    required this.termsDays,
    required this.period,
    required this.business,
    required this.client,
    required this.entries,
    this.signature,
    this.notes = '',
  });

  /// "TAX INVOICE"
  final String title;
  final String number;
  final DateTime issueDate;
  final DateTime dueDate;
  final int termsDays;
  final Period period;
  final BusinessDetails business;
  final Client client;
  final List<TimeEntry> entries;

  /// PNG or JPEG bytes of the signature. Null prints no image.
  final Uint8List? signature;
  final String notes;
}

const _ink = PdfColor.fromInt(0xFF000000);
const _grey = PdfColor.fromInt(0xFF666666);
const _headerBand = PdfColor.fromInt(0xFF3C3D3A);
const _balanceBand = PdfColor.fromInt(0xFFF5F4F3);
const _rule = PdfColor.fromInt(0xFFDDDDDD);

/// Builds the invoice in the layout of your earlier invoices: title and
/// number top left, your address top right, dates and terms, Bill To, the
/// subject, one line item (all hours x rate), Sub Total, Total, Balance Due,
/// and the signature block.
Future<Uint8List> buildInvoicePdf(
  InvoiceDocument inv,
  InvoiceFonts fonts, {
  bool compress = true,
}) async {
  final t = InvoiceTotals.compute(inv.client, inv.entries);
  final cur = inv.client.currency;
  final regular = pw.Font.ttf(fonts.regular);
  final bold = pw.Font.ttf(fonts.bold);
  final light = pw.Font.ttf(fonts.light);
  final theme = pw.ThemeData.withFont(base: regular, bold: bold)
      .copyWith(defaultTextStyle: pw.TextStyle(font: regular, fontSize: 9, color: _ink));

  final doc = pw.Document(
    compress: compress,
    theme: theme,
    title: '${inv.title} ${inv.number}',
    author: inv.business.name,
    creator: 'Monthtally',
    subject: invoiceSubject(inv.client, inv.period),
  );

  final grey = const pw.TextStyle(color: _grey);
  final strong = pw.TextStyle(font: bold, fontWeight: pw.FontWeight.bold);

  List<pw.Widget> lines(String text, {pw.TextStyle? style, pw.TextAlign? align}) => [
        for (final l in text.split('\n'))
          if (l.trim().isNotEmpty) pw.Text(l.trim(), style: style, textAlign: align),
      ];

  final b = inv.business;
  final c = inv.client;

  // Title, number and balance on the left; your details on the right.
  final top = pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(inv.title, style: pw.TextStyle(font: light, fontSize: 26)),
            pw.SizedBox(height: 2),
            pw.Text('Invoice# ${inv.number}',
                style: pw.TextStyle(font: bold, fontWeight: pw.FontWeight.bold, color: _grey)),
            pw.SizedBox(height: 22),
            pw.Text('Balance Due',
                style: pw.TextStyle(font: bold, fontWeight: pw.FontWeight.bold, fontSize: 7.5)),
            pw.Text(formatMoney(t.total, cur),
                style: pw.TextStyle(font: bold, fontWeight: pw.FontWeight.bold, fontSize: 11.5)),
          ],
        ),
      ),
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Text(b.name.isEmpty ? 'Your name' : b.name, style: strong),
          ...lines(b.address, style: grey, align: pw.TextAlign.right),
          if (b.email.isNotEmpty) pw.Text(b.email, style: grey),
          if (b.phone.isNotEmpty) pw.Text(b.phone, style: grey),
          if (b.taxId.isNotEmpty) pw.Text('Tax ID: ${b.taxId}', style: grey),
        ],
      ),
    ],
  );

  pw.Widget info(String k, String v) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 9),
        child: pw.Row(children: [
          pw.SizedBox(width: 120, child: pw.Text('$k :', style: grey)),
          pw.Text(v),
        ]),
      );

  final middle = pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Expanded(
        child: pw.Padding(
          padding: const pw.EdgeInsets.only(top: 12),
          child: pw.Column(children: [
            info('Invoice Date', formatInvoiceDate(inv.issueDate)),
            info('Terms', 'Net ${inv.termsDays}'),
            info('Due Date', formatInvoiceDate(inv.dueDate)),
          ]),
        ),
      ),
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Text('Bill To', style: grey),
          pw.Text(c.name, style: strong),
          ...lines(c.address, align: pw.TextAlign.right),
          if (c.email.isNotEmpty) pw.Text(c.email),
          if (c.reference.trim().isNotEmpty) pw.Text('Ref: ${c.reference.trim()}'),
        ],
      ),
    ],
  );

  final subject = pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text('Subject :', style: grey),
      pw.SizedBox(height: 4),
      pw.Text(invoiceSubject(c, inv.period)),
    ],
  );

  final white = pw.TextStyle(color: PdfColors.white, fontSize: 9);
  pw.Widget cell(String text,
          {pw.TextStyle? style, pw.Alignment align = pw.Alignment.centerLeft}) =>
      pw.Container(
        alignment: align,
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        child: pw.Text(text, style: style, textAlign: pw.TextAlign.right),
      );

  final table = pw.Table(
    columnWidths: const {
      0: pw.FixedColumnWidth(26),
      1: pw.FlexColumnWidth(),
      2: pw.FixedColumnWidth(62),
      3: pw.FixedColumnWidth(70),
      4: pw.FixedColumnWidth(90),
    },
    border: const pw.TableBorder(
        horizontalInside: pw.BorderSide(color: _rule, width: 0.6),
        bottom: pw.BorderSide(color: _rule, width: 0.6)),
    children: [
      pw.TableRow(
        decoration: const pw.BoxDecoration(color: _headerBand),
        verticalAlignment: pw.TableCellVerticalAlignment.middle,
        children: [
          cell('#', style: white, align: pw.Alignment.center),
          cell('Item & Description', style: white),
          cell('Qty\n(Hours)', style: white, align: pw.Alignment.centerRight),
          cell('Rate', style: white, align: pw.Alignment.centerRight),
          cell('Amount', style: white, align: pw.Alignment.centerRight),
        ],
      ),
      pw.TableRow(children: [
        cell('1', align: pw.Alignment.center),
        cell(c.itemName.trim().isEmpty ? 'Work' : c.itemName.trim(),
            style: const pw.TextStyle(fontSize: 8, color: _grey)),
        cell(t.totalHours.toStringAsFixed(2), align: pw.Alignment.centerRight),
        cell(formatAmount(t.rate, cur), align: pw.Alignment.centerRight),
        cell(formatAmount(t.subtotal, cur), align: pw.Alignment.centerRight),
      ]),
    ],
  );

  pw.Widget totalRow(String k, String v, {bool isBold = false, bool band = false}) =>
      pw.Container(
        color: band ? _balanceBand : null,
        padding: pw.EdgeInsets.symmetric(horizontal: 8, vertical: band ? 10 : 7),
        child: pw.Row(children: [
          pw.Expanded(
              child: pw.Text(k,
                  textAlign: pw.TextAlign.right, style: isBold ? strong : null)),
          pw.SizedBox(
              width: 100,
              child: pw.Text(v, textAlign: pw.TextAlign.right, style: isBold ? strong : null)),
        ]),
      );

  final totals = pw.Row(children: [
    pw.Expanded(child: pw.SizedBox()),
    pw.SizedBox(
      width: 255,
      child: pw.Column(children: [
        totalRow('Sub Total', formatAmount(t.subtotal, cur)),
        if (t.hasTax)
          totalRow('${t.taxLabel} (${formatHours(t.taxRatePercent)}%)',
              formatAmount(t.taxAmount, cur)),
        totalRow('Total', formatMoney(t.total, cur), isBold: true),
        totalRow('Balance Due', formatMoney(t.total, cur), isBold: true, band: true),
      ]),
    ),
  ]);

  final signature = pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      if (inv.signature != null)
        pw.Container(
          height: 42,
          width: 150,
          alignment: pw.Alignment.bottomLeft,
          child: pw.Image(pw.MemoryImage(inv.signature!), fit: pw.BoxFit.contain),
        )
      else
        pw.SizedBox(height: 42),
      pw.SizedBox(height: 4),
      pw.Text(b.name),
      pw.Text('Authorized Signature', style: grey),
    ],
  );

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(44, 48, 44, 40),
      footer: (ctx) => ctx.pagesCount > 1
          ? pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text('${ctx.pageNumber}',
                  style: const pw.TextStyle(fontSize: 7, color: _grey)))
          : pw.SizedBox(),
      build: (ctx) => [
        top,
        pw.SizedBox(height: 26),
        middle,
        pw.SizedBox(height: 22),
        subject,
        pw.SizedBox(height: 14),
        table,
        pw.SizedBox(height: 4),
        totals,
        if (b.paymentDetails.trim().isNotEmpty) ...[
          pw.SizedBox(height: 16),
          pw.Text('Payment details :', style: grey),
          pw.SizedBox(height: 4),
          ...lines(b.paymentDetails),
        ],
        if (inv.notes.trim().isNotEmpty) ...[
          pw.SizedBox(height: 16),
          ...lines(inv.notes, style: grey),
        ],
        pw.SizedBox(height: 50),
        signature,
      ],
    ),
  );

  return doc.save();
}
