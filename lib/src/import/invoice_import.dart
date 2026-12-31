import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../billing.dart';
import 'pdf_text.dart';
import 'timesheet_import.dart' show parseLooseDate;

/// What was read from an old invoice PDF (made in Zoho Invoice, or by
/// Monthtally). Anything not found is null or empty, for the preview to
/// fill in.
class InvoiceRead {
  InvoiceRead({
    this.number = '',
    this.issueDate,
    this.dueDate,
    this.billTo = '',
    this.period,
    this.total,
    this.currency = '',
    this.hours,
    this.looksLikeCreditNote = false,
    List<String>? warnings,
  }) : warnings = warnings ?? [];

  String number;
  DateTime? issueDate;
  DateTime? dueDate;
  String billTo;

  /// The month billed: from the subject ("… work done for November 2026"),
  /// else the month before the invoice date.
  Period? period;
  double? total;

  /// ISO code from the currency sign, e.g. INR for ₹. Empty when no sign.
  String currency;

  /// Total quantity of the line items (hours), when the table could be read.
  double? hours;
  bool looksLikeCreditNote;
  final List<String> warnings;
}

const _signs = {'₹': 'INR', '£': 'GBP', '€': 'EUR', r'$': 'USD', 'Rs': 'INR', 'Rs.': 'INR'};

const _monthNames = [
  'january', 'february', 'march', 'april', 'may', 'june', 'july', 'august',
  'september', 'october', 'november', 'december',
];

final _amount = RegExp(r'(₹|£|€|\$|Rs\.?|INR|GBP|EUR|USD)?\s*(-?\d{1,3}(?:,\d{2,3})*(?:\.\d{1,2})|-?\d+\.\d{1,2})');

double? _number(String s) => double.tryParse(s.replaceAll(',', ''));

/// The invoice number in a file name such as "INV-000039.pdf", if any.
String numberFromFileName(String path) {
  final m = RegExp(r'([A-Za-z]{2,}[-_ ]?\d{2,})').firstMatch(p.basenameWithoutExtension(path));
  return m == null ? '' : m[1]!.replaceAll('_', '-').replaceAll(' ', '-').toUpperCase();
}

/// Reads an invoice PDF. Never throws: when the text can't be read, the
/// result carries the number from the file name and a warning.
InvoiceRead readInvoicePdf(Uint8List bytes, {String fileName = ''}) {
  List<PdfTextLine> lines;
  try {
    lines = pdfLines(readPdfText(bytes));
  } catch (e) {
    return InvoiceRead(
      number: numberFromFileName(fileName),
      warnings: ['The text of this PDF couldn\'t be read ($e). Fill in the details.'],
    );
  }
  if (lines.isEmpty) {
    return InvoiceRead(
      number: numberFromFileName(fileName),
      warnings: ['This PDF has no text to read (it may be a scan). Fill in the details.'],
    );
  }
  return parseInvoiceLines(lines, fileName: fileName);
}

/// Pulls the invoice's details out of its lines of text.
InvoiceRead parseInvoiceLines(List<PdfTextLine> lines, {String fileName = ''}) {
  final out = InvoiceRead();
  String flat(PdfTextLine l) => l.runs.map((r) => r.text.trim()).join(' ').replaceAll(RegExp(r'\s+'), ' ');
  final texts = lines.map(flat).toList();
  final all = texts.join('\n');

  out.looksLikeCreditNote = RegExp(r'\bcredit\s+note\b', caseSensitive: false).hasMatch(all);

  // Number.
  final num = RegExp(r'(?:Invoice|Credit\s+Note)\s*(?:#|No\.?|Number)\s*:?\s*([A-Za-z0-9][A-Za-z0-9\-/]*\d)',
          caseSensitive: false)
      .firstMatch(all);
  out.number = num?[1]?.trim() ?? numberFromFileName(fileName);
  if (num == null) {
    out.warnings.add(out.number.isEmpty
        ? 'No invoice number found.'
        : 'Invoice number taken from the file name.');
  }

  // Dates.
  DateTime? dateAfter(String label) {
    final m = RegExp('$label\\s*:?\\s*([0-9A-Za-z][0-9A-Za-z ,./-]{5,18}?\\d{2,4})\\b',
            caseSensitive: false)
        .firstMatch(all);
    return m == null ? null : parseLooseDate(m[1]!.trim());
  }

  out.issueDate = dateAfter(r'(?:Invoice|Credit\s+Note)\s+Date') ?? dateAfter(r'\bDate');
  out.dueDate = dateAfter(r'Due\s+Date');
  if (out.issueDate == null) out.warnings.add('No invoice date found.');

  // Total: the "Total" line (not Sub Total), else Balance Due.
  ({double value, String currency})? amountOn(bool Function(String) match) {
    for (var i = 0; i < texts.length; i++) {
      if (!match(texts[i])) continue;
      for (final candidate in [texts[i], if (i + 1 < texts.length) texts[i + 1]]) {
        final found = _amount.allMatches(candidate).toList();
        if (found.isEmpty) continue;
        final m = found.last;
        final v = _number(m[2]!);
        if (v == null) continue;
        final sign = m[1] ?? '';
        return (value: v, currency: _signs[sign] ?? (sign.length == 3 ? sign : ''));
      }
    }
    return null;
  }

  final total = amountOn((t) => RegExp(r'^Total\b', caseSensitive: false).hasMatch(t) ||
          RegExp(r'\s(?<!Sub\s)Total\s', caseSensitive: false).hasMatch(' $t ')) ??
      amountOn((t) => RegExp(r'Balance\s+Due', caseSensitive: false).hasMatch(t));
  out.total = total?.value;
  out.currency = total?.currency ?? '';
  if (out.currency.isEmpty) {
    for (final m in _amount.allMatches(all)) {
      final sign = m[1];
      if (sign != null && _signs.containsKey(sign)) {
        out.currency = _signs[sign]!;
        break;
      }
    }
  }
  if (out.total == null) out.warnings.add('No total found.');

  // Bill To: the text under the "Bill To" label, in the same column.
  for (var i = 0; i < lines.length; i++) {
    final label = lines[i].runs.where((r) => RegExp(r'^bill', caseSensitive: false).hasMatch(r.text.trim()));
    if (label.isEmpty || !RegExp(r'Bill\s+To', caseSensitive: false).hasMatch(texts[i])) continue;
    final x = label.first.x;
    final right = x > 250;
    for (var j = i + 1; j < lines.length && j <= i + 3; j++) {
      final runs = lines[j].runs.where((r) => right ? r.x > 250 : r.x < 300).toList();
      if (runs.isEmpty) continue;
      out.billTo = runs.map((r) => r.text.trim()).join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      break;
    }
    break;
  }
  if (out.billTo.isEmpty) out.warnings.add('No "Bill To" name found.');

  // Month billed.
  final month = RegExp('\\b(${_monthNames.join('|')})\\s+(\\d{4})\\b', caseSensitive: false);
  for (var i = 0; i < texts.length && out.period == null; i++) {
    if (!RegExp(r'^Subject', caseSensitive: false).hasMatch(texts[i])) continue;
    for (final t in texts.skip(i).take(3)) {
      final m = month.firstMatch(t);
      if (m != null) {
        out.period = Period(int.parse(m[2]!), _monthNames.indexOf(m[1]!.toLowerCase()) + 1);
        break;
      }
    }
  }
  if (out.period == null) {
    final m = RegExp('(?:for|period)\\s+(?:the\\s+month\\s+of\\s+)?(${_monthNames.join('|')})\\s+(\\d{4})',
            caseSensitive: false)
        .firstMatch(all);
    if (m != null) {
      out.period = Period(int.parse(m[2]!), _monthNames.indexOf(m[1]!.toLowerCase()) + 1);
    }
  }
  if (out.period == null && out.issueDate != null) {
    final d = out.issueDate!;
    out.period = d.month == 1 ? Period(d.year - 1, 12) : Period(d.year, d.month - 1);
    out.warnings.add('Month taken as the one before the invoice date.');
  }

  // Hours: the quantities of the item lines, between the table header and
  // the Sub Total or Total.
  final head = texts.indexWhere((t) => RegExp(r'\b(Qty|Quantity|Hours)\b', caseSensitive: false).hasMatch(t));
  if (head >= 0) {
    var hours = 0.0;
    var items = 0;
    for (final t in texts.skip(head + 1)) {
      if (RegExp(r'^(Sub\s*Total|Total)\b', caseSensitive: false).hasMatch(t)) break;
      final nums = RegExp(r'-?\d{1,3}(?:,\d{2,3})*(?:\.\d+)?|-?\d+(?:\.\d+)?')
          .allMatches(t)
          .map((m) => _number(m[0]!))
          .whereType<double>()
          .toList();
      // "1 Software Development 105.00 480.00 50,400.00": qty, rate, amount.
      if (nums.length >= 3) {
        hours += nums[nums.length - 3];
        items++;
      }
    }
    if (items > 0) out.hours = round2(hours);
  }
  return out;
}
