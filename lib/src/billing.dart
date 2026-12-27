import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import 'models.dart';

/// Rounds to 2 decimal places (cents, paise, pence), half away from zero.
double round2(double v) {
  final scaled = v * 100;
  final r = scaled.isNegative ? -((-scaled) + 1e-9).round() : (scaled + 1e-9).round();
  return r / 100;
}

/// A calendar month, the billing period.
class Period implements Comparable<Period> {
  const Period(this.year, this.month);

  factory Period.of(DateTime d) => Period(d.year, d.month);

  final int year;
  final int month;

  DateTime get first => DateTime(year, month, 1);
  DateTime get last => DateTime(year, month + 1, 0);
  int get days => last.day;

  Period get next => Period.of(DateTime(year, month + 1, 1));
  Period get previous => Period.of(DateTime(year, month - 1, 1));

  bool contains(DateTime d) => d.year == year && d.month == month;

  /// `2026-12`
  String get key => '$year-${month.toString().padLeft(2, '0')}';

  /// `December 2026`
  String get label => DateFormat('MMMM yyyy', 'en_US').format(first);

  @override
  int compareTo(Period other) =>
      year != other.year ? year.compareTo(other.year) : month.compareTo(other.month);

  @override
  bool operator ==(Object other) =>
      other is Period && other.year == year && other.month == month;

  @override
  int get hashCode => Object.hash(year, month);

  @override
  String toString() => key;
}

/// Entries by date; entries on the same day keep the order you added them.
List<TimeEntry> sortByDate(Iterable<TimeEntry> entries) {
  final indexed = entries.toList().asMap().entries.toList()
    ..sort((a, b) {
      final c = a.value.date.compareTo(b.value.date);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  return [for (final e in indexed) e.value];
}

/// One person's hours in a month for one client, at their rate.
class PersonHours {
  const PersonHours(this.personId, this.hours, this.rate);

  /// Empty for you.
  final String personId;
  final double hours;
  final double rate;

  double get amount => round2(hours * rate);
}

/// What the invoice bills: all hours of the month as one line.
///
/// Each person's hours are billed at their own rate for the client (yours is
/// the client's rate), and the line's amount is the sum. When everyone has
/// the same rate the line reads hours x rate as before; when rates differ,
/// Rate shows the average (amount / hours) and Amount is the exact sum.
class InvoiceTotals {
  InvoiceTotals._({
    required this.totalHours,
    required this.rate,
    required this.byPerson,
    required this.subtotal,
    required this.taxLabel,
    required this.taxRatePercent,
    required this.taxAmount,
    required this.total,
  });

  factory InvoiceTotals.compute(Client client, Iterable<TimeEntry> entries) {
    // Sum in hundredths of an hour so 0.1 + 0.2 stays exact. People keep the
    // order they first appear in.
    final hundredths = <String, int>{};
    for (final e in entries) {
      hundredths[e.personId] = (hundredths[e.personId] ?? 0) + (e.hours * 100).round();
    }
    final byPerson = [
      for (final e in hundredths.entries) PersonHours(e.key, e.value / 100, client.rateFor(e.key)),
    ];
    final hours = hundredths.values.fold<int>(0, (s, h) => s + h) / 100;
    final rates = byPerson.map((x) => x.rate).toSet();
    final double subtotal;
    final double rate;
    if (rates.length <= 1) {
      rate = rates.isEmpty ? client.hourlyRate : rates.first;
      subtotal = round2(hours * rate);
    } else {
      subtotal = round2(byPerson.fold<double>(0, (s, x) => s + x.hours * x.rate));
      rate = hours == 0 ? client.hourlyRate : round2(subtotal / hours);
    }
    final tax = round2(subtotal * client.taxRatePercent / 100);
    return InvoiceTotals._(
      totalHours: hours,
      rate: rate,
      byPerson: byPerson,
      subtotal: subtotal,
      taxLabel: client.taxLabel.trim().isEmpty ? 'Tax' : client.taxLabel.trim(),
      taxRatePercent: client.taxRatePercent,
      taxAmount: tax,
      total: round2(subtotal + tax),
    );
  }

  final double totalHours;
  /// The rate printed on the line: everyone's rate when it is the same,
  /// otherwise the average.
  final double rate;

  /// Hours and rate for each person, in the order they first appear.
  final List<PersonHours> byPerson;

  /// True when people on this invoice have different rates.
  bool get mixedRates => byPerson.map((x) => x.rate).toSet().length > 1;
  final double subtotal;
  final String taxLabel;
  final double taxRatePercent;
  final double taxAmount;
  final double total;

  bool get hasTax => taxRatePercent != 0;
}

/// The number the next new invoice gets, e.g. `INV-000040`. Does not use it.
/// Numbers in [used] are skipped, so a number is never given out twice even
/// if the next number in Settings is set back.
String peekInvoiceNumber(Settings s, [Iterable<String> used = const []]) =>
    formatInvoiceNumber(s.invoicePrefix, _free(s.invoicePrefix, s.nextInvoiceNumber,
        s.invoiceNumberDigits, used), s.invoiceNumberDigits);

/// Uses up the next free number.
String takeInvoiceNumber(Settings s, [Iterable<String> used = const []]) {
  final n = _free(s.invoicePrefix, s.nextInvoiceNumber, s.invoiceNumberDigits, used);
  s.nextInvoiceNumber = n + 1;
  return formatInvoiceNumber(s.invoicePrefix, n, s.invoiceNumberDigits);
}

/// Gives back [number] if it was the last one taken (a discarded draft), so
/// the series has no gap. Returns false, changing nothing, for any other.
bool giveBackInvoiceNumber(Settings s, String number) {
  if (s.nextInvoiceNumber <= 1 ||
      number != formatInvoiceNumber(s.invoicePrefix, s.nextInvoiceNumber - 1,
          s.invoiceNumberDigits)) {
    return false;
  }
  s.nextInvoiceNumber--;
  return true;
}

/// The next credit note number, e.g. `CN-000001`. Does not use it.
String peekCreditNoteNumber(Settings s, [Iterable<String> used = const []]) =>
    formatInvoiceNumber(s.creditNotePrefix, _free(s.creditNotePrefix,
        s.nextCreditNoteNumber, s.invoiceNumberDigits, used), s.invoiceNumberDigits);

String takeCreditNoteNumber(Settings s, [Iterable<String> used = const []]) {
  final n = _free(s.creditNotePrefix, s.nextCreditNoteNumber, s.invoiceNumberDigits, used);
  s.nextCreditNoteNumber = n + 1;
  return formatInvoiceNumber(s.creditNotePrefix, n, s.invoiceNumberDigits);
}

int _free(String prefix, int from, int digits, Iterable<String> used) {
  final taken = used.toSet();
  var n = from;
  while (taken.contains(formatInvoiceNumber(prefix, n, digits))) {
    n++;
  }
  return n;
}

String formatInvoiceNumber(String prefix, int number, int digits) =>
    '$prefix${number.toString().padLeft(digits, '0')}';

/// "Software Development work done for November 2026"
String invoiceSubject(Client client, Period period) {
  final item = client.itemName.trim().isEmpty ? 'Work' : client.itemName.trim();
  return '$item work done for ${period.label}';
}

DateTime dueDateFor(DateTime issue, int termsDays) =>
    dateOnly(issue).add(Duration(days: termsDays));

/// The issue date for a period's invoice: today, but never before the end
/// of the period, so an invoice made early still carries the month-end date.
DateTime issueDateFor(Period period, DateTime today) {
  final t = dateOnly(today);
  return t.isBefore(period.last) ? period.last : t;
}

/// Makes a name safe for a file on Linux, macOS and Windows.
String safeFileName(String s) {
  final cleaned = s
      .trim()
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^[-.]+|[-.]+$'), '');
  return cleaned.isEmpty ? 'client' : cleaned;
}

class OutputFiles {
  OutputFiles(this.folder, this.timesheet, this.invoice);
  final String folder;
  final String timesheet;
  final String invoice;
}

/// `<base>/Acevin-Energy/2026-11/Timesheet_November_2026.xlsx` and
/// `<base>/Acevin-Energy/2026-11/INV-000040.pdf`.
OutputFiles outputFilesFor(
    String baseDir, Period period, Client client, String invoiceNumber) {
  final folder = p.join(baseDir, safeFileName(client.name), period.key);
  final month = DateFormat('MMMM_yyyy', 'en_US').format(period.first);
  return OutputFiles(
    folder,
    p.join(folder, 'Timesheet_$month.xlsx'),
    p.join(folder, '${safeFileName(invoiceNumber)}.pdf'),
  );
}

/// Proton Drive folder, e.g. `/my-files/Invoices/Acevin-Energy/2026-11`.
String remoteFolderFor(Settings s, Client client, Period period) {
  var base = s.protonFolder.trim();
  if (base.isEmpty) base = '/my-files/Invoices';
  if (!base.startsWith('/')) base = '/$base';
  while (base.length > 1 && base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  return s.protonSubfolders
      ? '$base/${safeFileName(client.name)}/${period.key}'
      : base;
}

/// Currencies offered in the currency dropdowns; any other 3-letter code can
/// be added.
const commonCurrencies = ['INR', 'GBP', 'EUR', 'USD', 'CHF', 'AUD', 'CAD', 'SGD', 'AED', 'JPY'];

/// Error text for a currency code, or null when it is 3 letters.
String? checkCurrencyCode(String v) =>
    RegExp(r'^[A-Z]{3}$').hasMatch(v.trim().toUpperCase()) ? null : '3-letter code, e.g. INR';

/// Amount without a currency sign, as in the invoice table: `50,400.00`.
/// Rupees use Indian grouping (`1,00,000.00`).
String formatAmount(double amount, String currency) =>
    currency.trim().toUpperCase() == 'INR'
        ? NumberFormat('#,##,##0.00', 'en_IN').format(amount)
        : NumberFormat('#,##0.00', 'en_US').format(amount);

/// Currency text such as `₹1,250.00`, `£80.00` or `CHF 95.00`.
String formatMoney(double amount, String currency) {
  final code = currency.trim().toUpperCase();
  String symbol;
  try {
    symbol = NumberFormat.simpleCurrency(locale: 'en_US', name: code)
        .currencySymbol;
  } catch (_) {
    symbol = code;
  }
  if (symbol == code) symbol = '$code ';
  return '$symbol${formatAmount(amount, code)}';
}

/// `8`, `7.5`, `7.25`
String formatHours(double h) {
  final s = h.toStringAsFixed(2);
  return s.replaceFirst(RegExp(r'\.?0+$'), '');
}

String formatDate(DateTime d) => DateFormat('d MMM yyyy', 'en_US').format(d);

/// Dates on the invoice: `03/12/2026`.
String formatInvoiceDate(DateTime d) => DateFormat('dd/MM/yyyy', 'en_US').format(d);
