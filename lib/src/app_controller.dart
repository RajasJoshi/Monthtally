import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import 'billing.dart';
import 'export/invoice_pdf.dart';
import 'export/timesheet_xlsx.dart';
import 'models.dart';
import 'store.dart';
import 'upload/proton_drive_cli.dart';
import 'upload/uploader.dart';

typedef UploaderFactory = DriveUploader Function(Settings settings);

DriveUploader protonCliUploaderFor(Settings s) => ProtonDriveCliUploader(
      executable: s.protonCliPath.trim().isEmpty ? 'proton-drive' : s.protonCliPath.trim(),
      fileConflictStrategy: s.protonFileConflictStrategy,
    );

/// Holds the app's data and does the work: saving, making the two files and
/// uploading them. The UI only calls into this.
class AppController extends ChangeNotifier {
  AppController({
    required this.store,
    required this.defaultOutputDir,
    required this.fontLoader,
    this.uploaderFactory = protonCliUploaderFor,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final DataStore store;

  /// Used when Settings has no output folder.
  final String defaultOutputDir;
  final Future<InvoiceFonts> Function() fontLoader;
  final UploaderFactory uploaderFactory;
  final DateTime Function() clock;

  AppData data = AppData();

  /// One-off message for the start-up banner, e.g. that data was moved.
  String? startupNotice;
  bool loaded = false;
  String? loadError;

  Settings get settings => data.settings;
  /// Clients in use (not archived).
  List<Client> get clients =>
      List.unmodifiable(data.clients.where((c) => !c.archived));

  List<Client> get archivedClients =>
      List.unmodifiable(data.clients.where((c) => c.archived));

  String get outputDir =>
      settings.outputDir.trim().isEmpty ? defaultOutputDir : settings.outputDir.trim();

  DriveUploader get uploader => uploaderFactory(settings);

  /// Result of the last upload-tool check, for the program in Settings.
  DriveStatus? toolStatus;
  String? _toolCheckedFor;
  Future<DriveStatus>? _toolCheck;

  /// Checks once per program path that the upload tool is installed and new
  /// enough (start-up, and again when the path in Settings changes).
  Future<DriveStatus> checkUploadTool({bool force = false}) {
    final key = settings.protonCliPath.trim();
    if (!force && _toolCheckedFor == key && _toolCheck != null) return _toolCheck!;
    _toolCheckedFor = key;
    return _toolCheck = uploader.checkTool().then((s) {
      if (_toolCheckedFor == key) {
        toolStatus = s;
        notifyListeners();
      }
      return s;
    });
  }

  Future<void> load() async {
    try {
      data = await store.load();
      loadError = null;
    } catch (e) {
      loadError = '$e';
      data = AppData();
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    if (loadError != null) {
      // Never overwrite a data file we couldn't read.
      notifyListeners();
      throw StateError('Not saved: the data file could not be read ($loadError).');
    }
    await store.save(data);
    notifyListeners();
  }

  // ---- Clients ----

  Client? clientById(String id) {
    for (final c in data.clients) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// Adds or updates a client. [renamedProjects] maps old project names to
  /// new ones; this client's time entries are updated to the new names.
  /// Removing a project from the list leaves existing entries as they are.
  Future<void> saveClient(Client client,
      {Map<String, String> renamedProjects = const {}}) async {
    if (renamedProjects.isNotEmpty) {
      for (final e in data.entries) {
        if (e.clientId != client.id) continue;
        final renamed = renamedProjects[e.project];
        if (renamed != null) e.project = renamed;
      }
    }
    final i = data.clients.indexWhere((c) => c.id == client.id);
    if (i < 0) {
      data.clients.add(client);
    } else {
      data.clients[i] = client;
    }
    data.clients.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    await _save();
  }

  /// True when the client has hours or invoices, which are records to keep.
  bool hasRecords(String clientId) =>
      data.entries.any((e) => e.clientId == clientId) ||
      data.invoices.any((i) => i.clientId == clientId);

  /// Removes a client from use. A client with hours or invoices is archived
  /// (hidden, everything kept); only a client with no records is deleted.
  /// Returns true when it was archived.
  Future<bool> removeClient(String id) async {
    final client = clientById(id);
    if (client == null) return false;
    final archive = hasRecords(id);
    if (archive) {
      client.archived = true;
    } else {
      data.clients.removeWhere((c) => c.id == id);
    }
    await _save();
    return archive;
  }

  Future<void> restoreClient(String id) async {
    clientById(id)?.archived = false;
    await _save();
  }

  // ---- Time entries ----

  /// Entries by date; same-day entries keep the order they were added.
  List<TimeEntry> entriesFor(String clientId, Period period) => sortByDate(
      data.entries.where((e) => e.clientId == clientId && period.contains(e.date)));

  Future<void> saveEntry(TimeEntry entry) async {
    final i = data.entries.indexWhere((e) => e.id == entry.id);
    if (i < 0) {
      data.entries.add(entry);
    } else {
      data.entries[i] = entry;
    }
    _remember(entry);
    await _save();
  }

  /// New project and activity names become suggestions next time.
  void _remember(TimeEntry e) {
    final project = e.project.trim();
    final client = clientById(e.clientId);
    if (project.isNotEmpty && client != null && !client.projects.contains(project)) {
      client.projects.add(project);
    }
    final activity = e.activity.trim();
    if (activity.isNotEmpty && !settings.activities.contains(activity)) {
      settings.activities.add(activity);
    }
  }

  Future<void> deleteEntry(String id) async {
    data.entries.removeWhere((e) => e.id == id);
    await _save();
  }

  /// Adds an entry on every Monday to Friday of [period] that has none yet
  /// for this client. Returns how many were added.
  Future<int> fillWeekdays(String clientId, Period period, double hours,
      String description, {String project = '', String activity = ''}) async {
    final taken = entriesFor(clientId, period).map((e) => e.date.day).toSet();
    var added = 0;
    for (var d = 1; d <= period.days; d++) {
      final date = DateTime(period.year, period.month, d);
      if (date.weekday >= DateTime.saturday || taken.contains(d)) continue;
      final e = TimeEntry(
          clientId: clientId,
          date: date,
          hours: hours,
          description: description,
          project: project,
          activity: activity);
      data.entries.add(e);
      _remember(e);
      added++;
    }
    if (added > 0) await _save();
    return added;
  }

  // ---- Settings ----

  Future<void> saveSettings(Settings s) async {
    data.settings = s;
    await _save();
  }

  // ---- Invoices ----

  InvoiceRecord? invoiceFor(String clientId, Period period) {
    for (final i in data.invoices) {
      if (i.clientId == clientId && i.year == period.year && i.month == period.month) {
        return i;
      }
    }
    return null;
  }

  List<InvoiceRecord> get invoicesNewestFirst => data.invoices.toList()
    ..sort((a, b) {
      final c = Period(b.year, b.month).compareTo(Period(a.year, a.month));
      return c != 0 ? c : b.number.compareTo(a.number);
    });

  /// The invoice number and dates a new invoice for [period] would get.
  ({String number, DateTime issue, DateTime due}) previewInvoice(
      String clientId, Period period) {
    final existing = invoiceFor(clientId, period);
    if (existing != null) {
      return (number: existing.number, issue: existing.issueDate, due: existing.dueDate);
    }
    final issue = issueDateFor(period, clock());
    return (
      number: peekInvoiceNumber(settings),
      issue: issue,
      due: dueDateFor(issue, settings.paymentTermsDays),
    );
  }

  Future<Uint8List?> _signature() async {
    final path = settings.signatureImagePath.trim();
    if (path.isEmpty) return null;
    final f = File(path);
    if (!await f.exists()) {
      throw StateError('The signature image $path is missing. '
          'Choose it again in Settings, or clear it to leave the signature out.');
    }
    return f.readAsBytes();
  }

  /// Makes (or remakes) the Excel timesheet and PDF invoice for one client
  /// and month. A month that already has an invoice keeps its number, so a
  /// corrected invoice replaces the old one rather than taking a new number.
  /// [issueDate] sets the invoice date (and with it the due date); without it
  /// a new invoice is dated today (never before the month's last day) and a
  /// remade one keeps its dates.
  Future<InvoiceRecord> generate(String clientId, Period period,
      {DateTime? issueDate}) async {
    final client = clientById(clientId);
    if (client == null) throw StateError('Client not found');
    final entries = entriesFor(clientId, period);
    if (entries.isEmpty) {
      throw StateError('There are no hours for ${client.name} in ${period.label}.');
    }

    final existing = invoiceFor(clientId, period);
    final number = existing?.number ?? peekInvoiceNumber(settings);
    final issue = issueDate != null
        ? dateOnly(issueDate)
        : existing?.issueDate ?? issueDateFor(period, clock());
    final due = issueDate == null && existing != null
        ? existing.dueDate
        : dueDateFor(issue, settings.paymentTermsDays);

    final files = outputFilesFor(outputDir, period, client, number);
    final xlsx = buildTimesheetXlsx(
      userName: settings.userNameForTimesheet,
      entries: entries,
    );
    final pdf = await buildInvoicePdf(
      InvoiceDocument(
        title: settings.invoiceTitle.trim().isEmpty ? 'INVOICE' : settings.invoiceTitle.trim(),
        number: number,
        issueDate: issue,
        dueDate: due,
        termsDays: due.difference(issue).inDays,
        period: period,
        business: settings.business,
        client: client,
        entries: entries,
        signature: await _signature(),
        notes: settings.invoiceNotes,
      ),
      await fontLoader(),
    );

    await Directory(files.folder).create(recursive: true);
    await _keepOldCopies(files);
    await _writeAtomic(files.timesheet, xlsx);
    await _writeAtomic(files.invoice, pdf);

    final total = InvoiceTotals.compute(client, entries).total;
    final InvoiceRecord record;
    if (existing != null) {
      record = existing
        ..issueDate = issue
        ..dueDate = due
        ..currency = client.currency
        ..total = total
        ..timesheetPath = files.timesheet
        ..invoicePath = files.invoice
        // The files changed, so they need uploading again.
        ..uploadedAt = null
        ..uploadedTo = '';
    } else {
      // Only now, with both files written, is the number used up.
      takeInvoiceNumber(settings);
      record = InvoiceRecord(
        number: number,
        clientId: clientId,
        year: period.year,
        month: period.month,
        issueDate: issue,
        dueDate: due,
        currency: client.currency,
        total: total,
        timesheetPath: files.timesheet,
        invoicePath: files.invoice,
      );
      data.invoices.add(record);
    }
    await _save();
    return record;
  }

  /// Files already issued are records: before they are made again, the old
  /// ones move to `superseded/<date_time>/` in the same folder. Nothing the
  /// app made is ever deleted.
  Future<void> _keepOldCopies(OutputFiles files) async {
    final old = [
      for (final path in [files.timesheet, files.invoice])
        if (await File(path).exists()) File(path),
    ];
    if (old.isEmpty) return;
    final stamp = DateFormat('yyyy-MM-dd_HHmmss', 'en_US').format(clock());
    var dir = Directory(p.join(files.folder, 'superseded', stamp));
    for (var n = 2; await dir.exists(); n++) {
      dir = Directory(p.join(files.folder, 'superseded', '${stamp}_$n'));
    }
    await dir.create(recursive: true);
    for (final f in old) {
      await f.rename(p.join(dir.path, p.basename(f.path)));
    }
  }

  static Future<void> _writeAtomic(String path, Uint8List bytes) async {
    final tmp = File('$path.part');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(path);
  }

  /// Sends both files of [record] to the configured Proton Drive folder.
  Future<UploadResult> upload(InvoiceRecord record) async {
    final files = [record.timesheetPath, record.invoicePath];
    for (final f in files) {
      if (!await File(f).exists()) {
        throw UploadException('$f is missing. Make the files again first.');
      }
    }
    final client = clientById(record.clientId);
    if (client == null) {
      throw UploadException('The client of ${record.number} was deleted.');
    }
    final remote = remoteFolderFor(settings, client, Period(record.year, record.month));
    final tool = await checkUploadTool();
    if (!tool.canUpload) throw UploadException(tool.message, state: tool.state);
    final up = uploader;
    await up.ensureFolder(remote);
    final result = await up.upload(files, remote);
    if (result.ok) {
      record
        ..uploadedAt = clock()
        ..uploadedTo = remote;
      await _save();
    }
    return result;
  }
}
