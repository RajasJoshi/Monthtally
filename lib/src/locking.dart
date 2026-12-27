import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'billing.dart';
import 'export/invoice_pdf.dart';
import 'models.dart';

/// Invoice locking.
///
/// When an invoice is issued, everything printed on it is copied into a
/// snapshot: your details, the client as it was, every time entry, the
/// totals, the number and dates, the notes and the signature image. The PDF
/// and timesheet are made from that snapshot and their SHA-256 is stored.
/// Later changes to the client, the rate, your address or the hours don't
/// touch an issued invoice; it is corrected only by a credit note.

/// Bumped when the invoice layout changes. A snapshot made from the same
/// layout gives the same PDF bytes again; another layout gives a new file.
const invoiceLayoutVersion = 1;

String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

Future<String> sha256OfFile(String path) async =>
    sha256Hex(await File(path).readAsBytes());

/// What an issued invoice or credit note says, fixed at the time it was
/// issued.
class InvoiceSnapshot {
  InvoiceSnapshot({
    required this.kind,
    required this.number,
    required this.title,
    required this.issueDate,
    required this.dueDate,
    required this.termsDays,
    required this.period,
    required this.business,
    required this.client,
    required this.entries,
    required this.timesheetUserName,
    required this.notes,
    required this.issuedAt,
    this.people = const {},
    this.signature,
    this.creditFor = '',
    this.creditForDate,
    this.reason = '',
    this.layoutVersion = invoiceLayoutVersion,
  });

  final InvoiceKind kind;
  final String number;
  final String title;
  final DateTime issueDate;
  final DateTime dueDate;
  final int termsDays;
  final Period period;
  final BusinessDetails business;
  final Client client;
  final List<TimeEntry> entries;
  final String timesheetUserName;

  /// Names of the other people on the timesheet (person id to name), as
  /// they were when it was issued.
  final Map<String, String> people;
  final String notes;
  final DateTime issuedAt;
  final Uint8List? signature;

  /// For a credit note: the invoice it cancels, and that invoice's date.
  final String creditFor;
  final DateTime? creditForDate;
  final String reason;
  final int layoutVersion;

  InvoiceTotals get totals => InvoiceTotals.compute(client, entries);

  /// Captures an invoice as it would be printed now.
  factory InvoiceSnapshot.capture({
    required String number,
    required Settings settings,
    required Client client,
    required List<TimeEntry> entries,
    required Period period,
    required DateTime issueDate,
    required DateTime dueDate,
    required DateTime issuedAt,
    Uint8List? signature,
  }) =>
      InvoiceSnapshot(
        kind: InvoiceKind.invoice,
        number: number,
        title: settings.invoiceTitle.trim().isEmpty ? 'INVOICE' : settings.invoiceTitle.trim(),
        issueDate: issueDate,
        dueDate: dueDate,
        termsDays: dueDate.difference(issueDate).inDays,
        period: period,
        business: BusinessDetails.fromJson(settings.business.toJson()),
        client: Client.fromJson(client.toJson()),
        entries: [for (final e in sortByDate(entries)) TimeEntry.fromJson(e.toJson())],
        timesheetUserName: settings.userNameForTimesheet,
        people: {
          for (final e in entries)
            if (e.personId.isNotEmpty) e.personId: settings.nameOf(e.personId),
        },
        notes: settings.invoiceNotes,
        issuedAt: issuedAt,
        signature: signature,
      );

  /// A credit note for the whole of [invoice]: same client, line and totals.
  factory InvoiceSnapshot.creditNoteFor(
    InvoiceSnapshot invoice, {
    required String number,
    required DateTime issueDate,
    required DateTime issuedAt,
    String reason = '',
  }) =>
      InvoiceSnapshot(
        kind: InvoiceKind.creditNote,
        number: number,
        title: 'CREDIT NOTE',
        issueDate: issueDate,
        dueDate: issueDate,
        termsDays: 0,
        period: invoice.period,
        business: invoice.business,
        client: invoice.client,
        entries: invoice.entries,
        timesheetUserName: invoice.timesheetUserName,
        people: invoice.people,
        notes: reason.trim().isEmpty ? '' : 'Reason: ${reason.trim()}',
        issuedAt: issuedAt,
        signature: invoice.signature,
        creditFor: invoice.number,
        creditForDate: invoice.issueDate,
        reason: reason.trim(),
      );

  /// The PDF's contents. [draft] prints "DRAFT" (drafts are not stamped).
  InvoiceDocument toDocument({bool draft = false}) {
    final credit = kind == InvoiceKind.creditNote;
    return InvoiceDocument(
      title: title,
      number: number,
      issueDate: issueDate,
      dueDate: dueDate,
      termsDays: termsDays,
      period: period,
      business: business,
      client: client,
      entries: entries,
      signature: signature,
      notes: notes,
      draft: draft,
      numberLabel: credit ? 'Credit Note#' : 'Invoice#',
      balanceLabel: credit ? 'Credit Total' : 'Balance Due',
      subject: credit ? 'Credit for $creditFor: ${invoiceSubject(client, period)}' : null,
      infoRows: credit
          ? [
              ('Credit Note Date', formatInvoiceDate(issueDate)),
              ('Invoice#', creditFor),
              if (creditForDate != null) ('Invoice Date', formatInvoiceDate(creditForDate!)),
            ]
          : null,
      stamp: draft ? null : issuedAt,
    );
  }

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        'number': number,
        'title': title,
        'issueDate': dateToJson(issueDate),
        'dueDate': dateToJson(dueDate),
        'termsDays': termsDays,
        'year': period.year,
        'month': period.month,
        'business': business.toJson(),
        'client': client.toJson(),
        'entries': entries.map((e) => e.toJson()).toList(),
        'timesheetUserName': timesheetUserName,
        if (people.isNotEmpty) 'people': people,
        'notes': notes,
        'issuedAt': issuedAt.toUtc().toIso8601String(),
        'signature': signature == null ? null : base64.encode(signature!),
        'creditFor': creditFor,
        'creditForDate': creditForDate == null ? null : dateToJson(creditForDate!),
        'reason': reason,
        'layoutVersion': layoutVersion,
        // For reading the file by eye; recomputed from the rest when loaded.
        'totals': {
          'hours': totals.totalHours,
          'rate': totals.rate,
          'subtotal': totals.subtotal,
          'tax': totals.taxAmount,
          'total': totals.total,
          'currency': client.currency,
        },
      };

  factory InvoiceSnapshot.fromJson(Map<String, Object?> j) => InvoiceSnapshot(
        kind: InvoiceKind.values.asNameMap()[j['kind']] ?? InvoiceKind.invoice,
        number: j['number'] as String,
        title: j['title'] as String? ?? 'INVOICE',
        issueDate: dateFromJson(j['issueDate'] as String),
        dueDate: dateFromJson(j['dueDate'] as String),
        termsDays: (j['termsDays'] as num?)?.toInt() ?? 0,
        period: Period((j['year'] as num).toInt(), (j['month'] as num).toInt()),
        business: BusinessDetails.fromJson((j['business'] as Map).cast()),
        client: Client.fromJson((j['client'] as Map).cast()),
        entries: [
          for (final e in (j['entries'] as List? ?? const []).whereType<Map>())
            TimeEntry.fromJson(e.cast()),
        ],
        timesheetUserName: j['timesheetUserName'] as String? ?? '',
        people: j['people'] is Map
            ? {
                for (final e in (j['people'] as Map).entries)
                  if (e.key is String && e.value is String) e.key as String: e.value as String,
              }
            : const {},
        notes: j['notes'] as String? ?? '',
        issuedAt: DateTime.parse(j['issuedAt'] as String),
        signature: j['signature'] is String ? base64.decode(j['signature'] as String) : null,
        creditFor: j['creditFor'] as String? ?? '',
        creditForDate:
            j['creditForDate'] is String ? dateFromJson(j['creditForDate'] as String) : null,
        reason: j['reason'] as String? ?? '',
        layoutVersion: (j['layoutVersion'] as num?)?.toInt() ?? invoiceLayoutVersion,
      );
}

/// How an issued file on disk compares with the hash stored at issue.
enum FileCheck { ok, changed, missing, notIssued }

/// Moves a version 1 data file over to version 2. Version 1 had no drafts:
/// every invoice was final as soon as it was made. Invoices you had already
/// uploaded become issued, with a snapshot taken now (marked as migrated)
/// and the hashes of their files as they are now. The others become drafts
/// that keep their numbers, for you to check and issue.
Future<int> migrateToV2(AppData data) async {
  if (data.loadedFormatVersion >= 2) return 0;
  var issued = 0;
  for (final r in data.invoices) {
    if (r.uploadedAt == null) {
      r.status = InvoiceStatus.draft;
      continue;
    }
    final client = data.clients.where((c) => c.id == r.clientId).firstOrNull;
    if (client == null) continue;
    final period = Period(r.year, r.month);
    final entries = data.entries
        .where((e) => e.clientId == r.clientId && period.contains(e.date))
        .toList();
    r
      ..status = InvoiceStatus.issued
      ..migrated = true
      ..issuedAt = r.uploadedAt
      ..snapshot = InvoiceSnapshot.capture(
        number: r.number,
        settings: data.settings,
        client: client,
        entries: entries,
        period: period,
        issueDate: r.issueDate,
        dueDate: r.dueDate,
        issuedAt: r.uploadedAt!,
      ).toJson();
    if (await File(r.invoicePath).exists()) r.pdfSha256 = await sha256OfFile(r.invoicePath);
    if (r.timesheetPath.isNotEmpty && await File(r.timesheetPath).exists()) {
      r.timesheetSha256 = await sha256OfFile(r.timesheetPath);
    }
    issued++;
  }
  data.loadedFormatVersion = 2;
  return issued;
}
