import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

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
    this.draft = false,
    this.numberLabel = 'Invoice#',
    this.balanceLabel = 'Balance Due',
    this.subject,
    this.infoRows,
    this.stamp,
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

  /// Prints "DRAFT" under the number: not issued yet.
  final bool draft;

  /// "Invoice#" or "Credit Note#".
  final String numberLabel;

  /// "Balance Due", or "Credit Total" on a credit note.
  final String balanceLabel;

  /// Replaces the usual "... work done for Month yyyy" subject.
  final String? subject;

  /// Replaces the Invoice Date / Terms / Due Date rows.
  final List<(String, String)>? infoRows;

  /// When set, the PDF's creation date and file ID come from this time and
  /// the number, so the same invoice always gives the same bytes (and the
  /// same SHA-256). Issued invoices are made this way.
  final DateTime? stamp;
}

// Colours and positions measured from your earlier invoice (INV-000039),
// in PDF points from the top-left corner of an A4 page.
const _black = PdfColor.fromInt(0xFF000000);
const _dark = PdfColor.fromInt(0xFF333333);
const _label = PdfColor.fromInt(0xFF817D7D);
const _itemGrey = PdfColor.fromInt(0xFF727272);
const _headerBand = PdfColor.fromInt(0xFF3C3D3A);
const _balanceBand = PdfColor.fromInt(0xFFF5F4F3);
const _rule = PdfColor.fromInt(0xFFE3E3E3);
const _draftRed = PdfColor.fromInt(0xFFC0392B);

const _left = 45.6;
const _right = 560.63;

/// Line pitch of the address blocks.
const _pitch = 11.55;

/// The space your earlier invoice gives the signature image: 195 x 107
/// pixels at 96 dpi. Other images are scaled to fit, keeping their shape.
const signatureBoxWidth = 146.25;
const signatureBoxHeight = 80.25;

/// Places text and boxes at measured positions. [top] is where the top of
/// the text's em box sits, as PDF tools such as pdfplumber report it; for
/// the Ubuntu font that is 0.121 x size below the top of the line box.
class _Sheet {
  _Sheet(this.width);
  final double width;
  final items = <pw.Widget>[];

  void text(String s, double x, double top, pw.TextStyle style, {bool alignRight = false}) {
    final y = top - 0.121 * style.fontSize!;
    items.add(
      alignRight
          ? pw.Positioned(
              right: width - x,
              top: y,
              child: pw.Text(s, style: style),
            )
          : pw.Positioned(
              left: x,
              top: y,
              child: pw.Text(s, style: style),
            ),
    );
  }

  /// Text centred on [cx].
  void centred(String s, double cx, double top, pw.TextStyle style) {
    const w = 40.0;
    items.add(
      pw.Positioned(
        left: cx - w / 2,
        top: top - 0.121 * style.fontSize!,
        child: pw.SizedBox(
          width: w,
          child: pw.Text(s, style: style, textAlign: pw.TextAlign.center),
        ),
      ),
    );
  }

  void box(double x0, double y0, double x1, double y1, PdfColor color) => items.add(
    pw.Positioned(
      left: x0,
      top: y0,
      child: pw.Container(width: x1 - x0, height: y1 - y0, color: color),
    ),
  );

  void image(Uint8List bytes, double x, double top, double w, double h) => items.add(
    pw.Positioned(
      left: x,
      top: top,
      child: pw.Container(
        width: w,
        height: h,
        alignment: pw.Alignment.bottomLeft,
        child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain),
      ),
    ),
  );
}

/// Builds the invoice in the layout of your earlier invoices: title and
/// number top left, your address top right, dates and terms, Bill To, the
/// subject, one line item (all hours x rate), Sub Total, Total, Balance Due,
/// and the signature block. Sizes, colours and positions follow INV-000039.
Future<Uint8List> buildInvoicePdf(
  InvoiceDocument inv,
  InvoiceFonts fonts, {
  bool compress = true,
}) async {
  final t = InvoiceTotals.compute(inv.client, inv.entries);
  final cur = inv.client.currency;
  final regular = pw.Font.ttf(fonts.regular);
  final bold = pw.Font.ttf(fonts.bold);
  final theme = pw.ThemeData.withFont(base: regular, bold: bold);

  final doc = pw.Document(
    // 1.4 keeps the creation date and file ID in plain text, so a stamped
    // invoice can fix them (see [InvoiceDocument.stamp]).
    version: PdfVersion.pdf_1_4,
    compress: compress,
    theme: theme,
    title: '${inv.title} ${inv.number}',
    author: inv.business.name,
    creator: 'Monthtally',
    subject: inv.subject ?? invoiceSubject(inv.client, inv.period),
  );

  pw.TextStyle r(double size, PdfColor color) =>
      pw.TextStyle(font: regular, fontSize: size, color: color);
  pw.TextStyle b(double size, PdfColor color) =>
      pw.TextStyle(font: bold, fontWeight: pw.FontWeight.bold, fontSize: size, color: color);

  List<String> lines(String text) => [
    for (final l in text.split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];

  final page = PdfPageFormat.a4;
  final s = _Sheet(page.width);
  final biz = inv.business;
  final c = inv.client;

  // Title, number and balance due, top left.
  s.text(inv.title, _left, 60.53, r(28, _black));
  s.text('${inv.numberLabel} ${inv.number}', _left, 90.13, b(10, _label));
  if (inv.draft) s.text('DRAFT', _left, 103.5, b(10, _draftRed));
  s.text(inv.balanceLabel, _left, 118.63, b(8, _dark));
  s.text(formatMoney(t.total, cur), _left, 128.82, b(12, _dark));

  // Your name and address, top right.
  s.text(biz.name.isEmpty ? 'Your name' : biz.name, _right, 57.88, b(10, _dark), alignRight: true);
  final bizLines = [
    ...lines(biz.address),
    if (biz.email.isNotEmpty) biz.email,
    if (biz.phone.isNotEmpty) biz.phone,
    if (biz.taxId.isNotEmpty) 'Tax ID: ${biz.taxId}',
  ];
  for (var i = 0; i < bizLines.length; i++) {
    s.text(bizLines[i], _right, 69.73 + _pitch * i, r(10, _label), alignRight: true);
  }
  // Your earlier invoice has four address lines; more push the rest down.
  var y = _pitch * (bizLines.length - 4).clamp(0, 99);

  // Dates and terms on the left, Bill To on the right.
  final info = inv.infoRows ??
      [
        ('Invoice Date', formatInvoiceDate(inv.issueDate)),
        ('Terms', 'Net ${inv.termsDays}'),
        ('Due Date', formatInvoiceDate(inv.dueDate)),
      ];
  for (var i = 0; i < info.length; i++) {
    s.text('${info[i].$1} :', 46.35, y + 182.19 + 19.05 * i, r(10, _label));
    s.text(info[i].$2, 174.34, y + 182.19 + 19.05 * i, r(10, _dark));
  }
  s.text('Bill To', 557.5, y + 165.99, r(10, _label), alignRight: true);
  s.text(c.name, 559.8, y + 177.54, b(10, _dark), alignRight: true);
  final billLines = [
    ...lines(c.address),
    if (c.email.isNotEmpty) c.email,
    if (c.reference.trim().isNotEmpty) 'Ref: ${c.reference.trim()}',
  ];
  for (var i = 0; i < billLines.length; i++) {
    s.text(billLines[i], 559.8, y + 189.39 + _pitch * i, r(10, _dark), alignRight: true);
  }
  y += _pitch * (billLines.length - 4).clamp(0, 99);

  // Subject.
  s.text('Subject :', _left, y + 266.34, r(10, _label));
  s.text(inv.subject ?? invoiceSubject(c, inv.period), _left, y + 282.88, r(10, _dark));

  // The one line: all hours x rate.
  const colItem = 71.33, colRate = 426.75, colAmount = 483.38;
  const pad = 7.5;
  s.box(_left, y + 309.15, _right, y + 339.75, _headerBand);
  final white = r(10, PdfColors.white);
  s.centred('#', 60.33, y + 320.15, white);
  s.text('Item & Description', colItem + pad, y + 320.15, white);
  s.text('Qty', colRate - pad, y + 314.38, white, alignRight: true);
  s.text('(Hours)', colRate - pad, y + 325.93, white, alignRight: true);
  s.text('Rate', colAmount - pad, y + 320.15, white, alignRight: true);
  s.text('Amount', _right - pad, y + 320.15, white, alignRight: true);

  s.centred('1', 60.33, y + 348.59, r(9, _black));
  s.text(
    c.itemName.trim().isEmpty ? 'Work' : c.itemName.trim(),
    colItem + pad,
    y + 349.41,
    r(8, _itemGrey),
  );
  s.text(
    t.totalHours.toStringAsFixed(2),
    colRate - pad,
    y + 348.59,
    r(9, _black),
    alignRight: true,
  );
  s.text(formatAmount(t.rate, cur), colAmount - pad, y + 348.59, r(9, _black), alignRight: true);
  s.text(formatAmount(t.subtotal, cur), _right - pad, y + 348.59, r(9, _black), alignRight: true);
  s.box(_left, y + 365.14, _right, y + 365.89, _rule);

  // Sub Total, tax (only when the client has a tax rate), Total, Balance Due.
  const labelRight = 451.84, valueRight = 553.11, rowStep = 25.38;
  s.text('Sub Total', labelRight, y + 375.10, r(9, _black), alignRight: true);
  s.text(formatAmount(t.subtotal, cur), valueRight, y + 375.10, r(9, _black), alignRight: true);
  if (t.hasTax) {
    y += rowStep;
    s.text(
      '${t.taxLabel} (${formatHours(t.taxRatePercent)}%)',
      labelRight,
      y + 375.10,
      r(9, _black),
      alignRight: true,
    );
    s.text(formatAmount(t.taxAmount, cur), valueRight, y + 375.10, r(9, _black), alignRight: true);
  }
  s.text('Total', labelRight, y + 400.48, b(9, _black), alignRight: true);
  s.text(formatMoney(t.total, cur), valueRight, y + 400.48, b(9, _black), alignRight: true);
  s.box(303.11, y + 417.30, _right, y + 447.30, _balanceBand);
  s.text(inv.balanceLabel, labelRight, y + 428.31, b(9, _black), alignRight: true);
  s.text(formatMoney(t.total, cur), valueRight, y + 428.31, b(9, _black), alignRight: true);

  // Payment details and notes, if you set them, between the totals and the
  // signature (your earlier invoice has neither).
  var extra = 447.30 + 18;
  void block(String? heading, List<String> body, PdfColor color) {
    if (body.isEmpty) return;
    if (heading != null) {
      s.text(heading, _left, y + extra, r(10, _label));
      extra += _pitch + 4;
    }
    for (final l in body) {
      s.text(l, _left, y + extra, r(10, color));
      extra += _pitch;
    }
    extra += 8;
  }

  block('Payment details :', lines(biz.paymentDetails), _dark);
  block(null, lines(inv.notes), _label);
  y += (extra - (447.30 + 18)).clamp(0, 9999);

  // Signature image, your name and "Authorized Signature".
  if (inv.signature != null) {
    s.image(inv.signature!, _left, y + 469.80, signatureBoxWidth, signatureBoxHeight);
  }
  s.text(biz.name, _left, y + 553.44, r(10, _dark));
  s.text('Authorized Signature', _left, y + 564.99, r(10, _label));

  doc.addPage(
    pw.Page(
      pageFormat: page,
      margin: pw.EdgeInsets.zero,
      build: (ctx) => pw.SizedBox(
        width: page.width,
        height: page.height,
        child: pw.Stack(children: s.items),
      ),
    ),
  );

  final bytes = await doc.save();
  final stamp = inv.stamp;
  return stamp == null ? bytes : _fixDateAndId(bytes, stamp, inv.number);
}

/// Replaces the PDF's creation date and file ID (which the pdf package sets
/// from the clock and a random number) with ones made from [stamp] and
/// [seed]. Both keep their length, so the cross-reference table stays right.
Uint8List _fixDateAndId(Uint8List bytes, DateTime stamp, String seed) {
  final u = stamp.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  final date = 'D:${u.year.toString().padLeft(4, '0')}${two(u.month)}${two(u.day)}'
      '${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
  final id = crypto.sha256.convert(utf8.encode('monthtally:$seed:$date')).toString();
  var text = latin1.decode(bytes);
  final before = text.length;
  text = text
      .replaceAll(RegExp(r'/CreationDate\(D:\d{14}Z\)'), '/CreationDate($date)')
      .replaceAll(RegExp(r'/ID\[<[0-9a-f]{64}><[0-9a-f]{64}>\]'), '/ID[<$id><$id>]');
  if (text.length != before) throw StateError('PDF stamp changed the file length');
  return Uint8List.fromList(latin1.encode(text));
}
