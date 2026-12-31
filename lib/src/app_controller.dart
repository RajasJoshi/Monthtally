import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import 'backups.dart';
import 'billing.dart';
import 'export/invoice_pdf.dart';
import 'export/timesheet_xlsx.dart';
import 'import/import_plan.dart';
import 'import/invoice_import.dart';
import 'import/timesheet_import.dart';
import 'locking.dart';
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
    this.backups,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final DataStore store;

  /// Local backups of the data file; null where there is no data file
  /// (tests with a memory store).
  final Backups? backups;

  /// The backup made at this start, if the data had changed since the last
  /// one, and why a backup couldn't be made, if it failed.
  File? lastBackup;
  String? backupError;

  /// Waits between automatic upload retries: three more tries after 3, 10
  /// and 30 seconds. Only temporary errors are tried again.
  List<Duration> uploadRetryDelays = const [
    Duration(seconds: 3),
    Duration(seconds: 10),
    Duration(seconds: 30),
  ];

  /// How the app waits between retries (tests make it instant).
  Future<void> Function(Duration) wait = Future<void>.delayed;

  /// Why the last upload of an invoice failed (by number), for this run of
  /// the app. Cleared when it uploads. Shown next to a Retry upload button.
  final uploadErrors = <String, String>{};

  /// Used when Settings has no output folder.
  final String defaultOutputDir;
  final Future<InvoiceFonts> Function() fontLoader;
  final UploaderFactory uploaderFactory;
  final DateTime Function() clock;

  AppData data = AppData();

  /// One-off message for the start-up banner, e.g. that data was moved.
  String? startupNotice;
  bool loaded = false;

  /// Goes up each time the data is loaded, so pages that copy values into
  /// their fields (Settings) start fresh after a backup is restored.
  int generation = 0;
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

  Future<void> load({bool backUp = true}) async {
    if (backUp && backups != null) {
      try {
        lastBackup = await backups!.backUp();
        backupError = null;
      } catch (e) {
        backupError = '$e';
      }
    }
    try {
      data = await store.load();
      loadError = null;
    } catch (e) {
      loadError = '$e';
      data = AppData();
    }
    if (loadError == null && data.loadedFormatVersion < AppData.formatVersion) {
      await _moveToCurrentFormat();
    }
    loaded = true;
    generation++;
    notifyListeners();
  }

  /// Moves an older data file to the current format, keeping a copy of the
  /// old file (`<data file>.v1`, `.v2`) first. Version 2 to 3 (other
  /// people) and 3 to 4 (imported invoices) change nothing in the data.
  Future<void> _moveToCurrentFormat() async {
    final from = data.loadedFormatVersion;
    await store.keepCopy('.v$from');
    final issued = await migrateToV2(data);
    data.loadedFormatVersion = AppData.formatVersion;
    final drafts = data.invoices.where((r) => r.isDraft).length;
    await store.save(data);
    if (from >= 2 || data.invoices.isEmpty) return;
    final notice = 'Invoices are now locked once issued. '
        '$issued uploaded invoice(s) are issued and locked; '
        '$drafts not yet uploaded are drafts for you to check and issue. '
        'A copy of the old data file is next to it, ending in .v$from.';
    startupNotice = startupNotice == null ? notice : '$startupNotice $notice';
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

  // ---- Backups ----

  /// Makes a backup now (Settings > Backups). Null when nothing changed
  /// since the newest backup.
  Future<File?> backUpNow() async {
    final b = backups;
    if (b == null) return null;
    final made = await b.backUp();
    notifyListeners();
    return made;
  }

  /// Puts a backup back as the data file and loads it. The data as it was
  /// is backed up first, so this can be undone the same way.
  Future<void> restoreBackup(BackupInfo backup) async {
    await backups!.restore(backup);
    await load(backUp: false);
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
      String description,
      {String project = '', String activity = '', String personId = ''}) async {
    final taken = entriesFor(clientId, period)
        .where((e) => e.personId == personId)
        .map((e) => e.date.day)
        .toSet();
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
          activity: activity,
          personId: personId);
      data.entries.add(e);
      _remember(e);
      added++;
    }
    if (added > 0) await _save();
    return added;
  }

  // ---- People ----

  /// Other people you can pick when adding hours (not archived).
  List<Person> get people => settings.activePeople;
  List<Person> get archivedPeople => settings.people.where((x) => x.archived).toList();

  bool personHasEntries(String id) => data.entries.any((e) => e.personId == id);

  /// Adds or updates [person] and their rate for each client ([rates], by
  /// client id; null or missing means the client's own rate).
  Future<void> savePerson(Person person, {Map<String, double?> rates = const {}}) async {
    person.name = person.name.trim();
    if (person.name.isEmpty) throw ArgumentError('A person needs a name.');
    final clash = settings.people.any((x) =>
        x.id != person.id && x.name.toLowerCase() == person.name.toLowerCase());
    if (clash || person.name.toLowerCase() == settings.userNameForTimesheet.toLowerCase()) {
      throw ArgumentError('${person.name} is already on the list.');
    }
    final i = settings.people.indexWhere((x) => x.id == person.id);
    if (i < 0) {
      settings.people.add(person);
    } else {
      settings.people[i] = person;
    }
    for (final r in rates.entries) {
      final client = clientById(r.key);
      if (client == null) continue;
      if (r.value == null) {
        client.personRates.remove(person.id);
      } else {
        client.personRates[person.id] = r.value!;
      }
    }
    await _save();
  }

  /// Deletes a person with no hours. A person with hours is archived
  /// instead, keeping their entries and rates. Returns true if deleted.
  Future<bool> removePerson(String id) async {
    final x = settings.personById(id);
    if (x == null) return false;
    final deleted = !personHasEntries(id);
    if (deleted) {
      settings.people.remove(x);
      for (final c in data.clients) {
        c.personRates.remove(id);
      }
    } else {
      x.archived = true;
    }
    await _save();
    return deleted;
  }

  Future<void> restorePerson(String id) async {
    settings.personById(id)?.archived = false;
    await _save();
  }

  // ---- Settings ----

  Future<void> saveSettings(Settings s) async {
    data.settings = s;
    await _save();
  }

  // ---- Invoices ----

  Iterable<String> get _usedNumbers => data.invoices.map((r) => r.number);

  InvoiceRecord? invoiceByNumber(String number) {
    for (final r in data.invoices) {
      if (r.number == number) return r;
    }
    return null;
  }

  /// The month's current invoice: a draft, or an issued invoice that no
  /// credit note has cancelled. Null when there is none.
  InvoiceRecord? invoiceFor(String clientId, Period period) {
    for (final i in data.invoices) {
      if (i.clientId == clientId &&
          i.year == period.year &&
          i.month == period.month &&
          i.isActiveInvoice) {
        return i;
      }
    }
    return null;
  }

  /// Every invoice and credit note for the month, oldest first.
  List<InvoiceRecord> invoicesFor(String clientId, Period period) => [
        for (final i in data.invoices)
          if (i.clientId == clientId && i.year == period.year && i.month == period.month) i,
      ];

  List<InvoiceRecord> get invoicesNewestFirst => data.invoices.toList()
    ..sort((a, b) {
      final c = Period(b.year, b.month).compareTo(Period(a.year, a.month));
      if (c != 0) return c;
      if (a.isCreditNote != b.isCreditNote) return a.isCreditNote ? -1 : 1;
      return b.number.compareTo(a.number);
    });

  /// The issued invoice that already bills [date]'s month for this client, if
  /// any. Changing hours in that month doesn't change the invoice, so the
  /// app warns first.
  InvoiceRecord? issuedInvoiceCovering(String clientId, DateTime date) {
    final r = invoiceFor(clientId, Period.of(date));
    return r != null && r.isIssued ? r : null;
  }

  /// The snapshot of an issued invoice or credit note.
  InvoiceSnapshot? snapshotOf(InvoiceRecord r) =>
      r.snapshot == null ? null : InvoiceSnapshot.fromJson(r.snapshot!);

  /// Hours on an issued invoice and hours logged for its month now, when
  /// they differ.
  ({double issued, double now})? hoursChangedSinceIssue(InvoiceRecord r) {
    final snap = snapshotOf(r);
    if (snap == null || r.isCreditNote) return null;
    final issued = snap.totals.totalHours;
    final now = round2(entriesFor(r.clientId, Period(r.year, r.month))
        .fold<double>(0, (sum, e) => sum + e.hours));
    return issued == now ? null : (issued: issued, now: now);
  }

  /// The client name an invoice was made out to (the snapshot's, once issued).
  String clientNameOf(InvoiceRecord r) =>
      snapshotOf(r)?.client.name ?? clientById(r.clientId)?.name ?? 'Deleted client';

  /// The invoice number and dates a new invoice for [period] would get.
  ({String number, DateTime issue, DateTime due}) previewInvoice(
      String clientId, Period period) {
    final existing = invoiceFor(clientId, period);
    if (existing != null) {
      return (number: existing.number, issue: existing.issueDate, due: existing.dueDate);
    }
    final issue = issueDateFor(period, clock());
    return (
      number: peekInvoiceNumber(settings, _usedNumbers),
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

  /// Makes (or makes again) the draft Excel timesheet and PDF invoice for
  /// one client and month. The PDF says DRAFT until you issue it. A draft
  /// keeps its number when made again. [issueDate] sets the invoice date
  /// (and with it the due date); without it a new draft is dated today
  /// (never before the month's last day) and a remade one keeps its dates.
  ///
  /// A month whose invoice is issued is locked: this throws, and the way to
  /// change it is a credit note, then a new invoice.
  Future<InvoiceRecord> generate(String clientId, Period period,
      {DateTime? issueDate}) async {
    final client = clientById(clientId);
    if (client == null) throw StateError('Client not found');
    final existing = invoiceFor(clientId, period);
    if (existing != null && existing.imported) {
      throw StateError('${existing.number} was imported for ${period.label} and is locked, '
          'so Monthtally doesn\'t make an invoice for that month.');
    }
    if (existing != null && existing.isIssued) {
      throw StateError('${existing.number} is issued and locked. To change it, make a '
          'credit note for it on the Invoices page, then a new invoice for ${period.label}.');
    }
    final entries = entriesFor(clientId, period);
    if (entries.isEmpty) {
      throw StateError('There are no hours for ${client.name} in ${period.label}.');
    }

    final number = existing?.number ?? peekInvoiceNumber(settings, _usedNumbers);
    final issue = issueDate != null
        ? dateOnly(issueDate)
        : existing?.issueDate ?? issueDateFor(period, clock());
    final due = issueDate == null && existing != null
        ? existing.dueDate
        : dueDateFor(issue, settings.paymentTermsDays);

    final snap = InvoiceSnapshot.capture(
      number: number,
      settings: settings,
      client: client,
      entries: entries,
      period: period,
      issueDate: issue,
      dueDate: due,
      issuedAt: clock(),
      signature: await _signature(),
    );
    final files = outputFilesFor(outputDir, period, client, number);
    await _writeFiles(files,
        timesheet: _timesheetBytes(snap, draft: true),
        pdf: await buildInvoicePdf(snap.toDocument(draft: true), await fontLoader()));

    final total = snap.totals.total;
    final InvoiceRecord record;
    if (existing != null) {
      record = existing
        ..issueDate = issue
        ..dueDate = due
        ..currency = client.currency
        ..total = total
        ..timesheetPath = files.timesheet
        ..invoicePath = files.invoice;
    } else {
      // Only now, with both files written, is the number used up.
      takeInvoiceNumber(settings, _usedNumbers);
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

  /// Issues a draft: fixes everything it says in a snapshot, makes the final
  /// timesheet and PDF from that snapshot (without DRAFT), stores their
  /// SHA-256 and locks it. The draft files move to `superseded/`.
  Future<InvoiceRecord> issue(InvoiceRecord draft) async {
    if (!draft.isDraft) throw StateError('${draft.number} is already issued.');
    final client = clientById(draft.clientId);
    if (client == null) throw StateError('The client of ${draft.number} was deleted.');
    final period = Period(draft.year, draft.month);
    final entries = entriesFor(draft.clientId, period);
    if (entries.isEmpty) {
      throw StateError('There are no hours for ${client.name} in ${period.label}.');
    }
    final snap = InvoiceSnapshot.capture(
      number: draft.number,
      settings: settings,
      client: client,
      entries: entries,
      period: period,
      issueDate: draft.issueDate,
      dueDate: draft.dueDate,
      // Whole seconds, so the stamped PDF can be made again exactly.
      issuedAt: DateTime.fromMillisecondsSinceEpoch(
          clock().millisecondsSinceEpoch ~/ 1000 * 1000),
      signature: await _signature(),
    );
    final xlsx = _timesheetBytes(snap);
    final pdf = await buildInvoicePdf(snap.toDocument(), await fontLoader());
    final files = outputFilesFor(outputDir, period, client, draft.number);
    await _writeFiles(files, timesheet: xlsx, pdf: pdf);
    draft
      ..status = InvoiceStatus.issued
      ..issuedAt = snap.issuedAt
      ..snapshot = snap.toJson()
      ..currency = client.currency
      ..total = snap.totals.total
      ..timesheetPath = files.timesheet
      ..invoicePath = files.invoice
      ..pdfSha256 = sha256Hex(pdf)
      ..timesheetSha256 = sha256Hex(xlsx)
      ..uploadedAt = null
      ..uploadedTo = '';
    await _save();
    return draft;
  }

  /// Throws unless [draft] can be discarded: only a draft, and only the last
  /// number given out, so numbers are never skipped or used twice.
  void checkCanDiscard(InvoiceRecord draft) {
    if (!draft.isDraft) {
      throw StateError('${draft.number} is issued; it is never deleted. '
          'To cancel it, make a credit note.');
    }
    final copy = Settings.fromJson(settings.toJson());
    if (!giveBackInvoiceNumber(copy, draft.number)) {
      throw StateError('${draft.number} can\'t be discarded, because a later number was '
          'given out after it and invoice numbers never have gaps. Issue it, or make it '
          'again with the right hours.');
    }
  }

  /// Discards a draft and gives its number back. Its files move to
  /// `superseded/`, like every file the app replaces.
  Future<void> discardDraft(InvoiceRecord draft) async {
    checkCanDiscard(draft);
    giveBackInvoiceNumber(settings, draft.number);
    final client = clientById(draft.clientId);
    if (client != null) {
      await _keepOldCopies(
          outputFilesFor(outputDir, Period(draft.year, draft.month), client, draft.number));
    }
    data.invoices.remove(draft);
    await _save();
  }

  /// Cancels an issued invoice in full with a credit note (`CN-` series),
  /// made from the invoice's snapshot. The month can then be invoiced again.
  Future<InvoiceRecord> creditNote(InvoiceRecord invoice, {String reason = ''}) async {
    final snap = snapshotOf(invoice);
    if (!invoice.isIssued || invoice.isCreditNote || snap == null) {
      throw StateError(invoice.imported
          ? '${invoice.number} was imported, so Monthtally can\'t make a credit note for it.'
          : 'Only an issued invoice can get a credit note.');
    }
    if (invoice.creditedBy.isNotEmpty) {
      throw StateError('${invoice.number} is already cancelled by ${invoice.creditedBy}.');
    }
    final number = peekCreditNoteNumber(settings, _usedNumbers);
    final now = DateTime.fromMillisecondsSinceEpoch(
        clock().millisecondsSinceEpoch ~/ 1000 * 1000);
    final cn = InvoiceSnapshot.creditNoteFor(snap,
        number: number, issueDate: dateOnly(now), issuedAt: now, reason: reason);
    final pdf = await buildInvoicePdf(cn.toDocument(), await fontLoader());
    final folder = p.dirname(invoice.invoicePath);
    final path = p.join(folder, '${safeFileName(number)}.pdf');
    await Directory(folder).create(recursive: true);
    await _writeAtomic(path, pdf);
    takeCreditNoteNumber(settings, _usedNumbers);
    final record = InvoiceRecord(
      number: number,
      kind: InvoiceKind.creditNote,
      status: InvoiceStatus.issued,
      clientId: invoice.clientId,
      year: invoice.year,
      month: invoice.month,
      issueDate: cn.issueDate,
      dueDate: cn.dueDate,
      currency: invoice.currency,
      total: cn.totals.total,
      timesheetPath: '',
      invoicePath: path,
      issuedAt: now,
      snapshot: cn.toJson(),
      pdfSha256: sha256Hex(pdf),
      creditFor: invoice.number,
    );
    data.invoices.add(record);
    invoice.creditedBy = number;
    await _save();
    return record;
  }

  /// Compares an issued record's files with the SHA-256 stored at issue.
  Future<({FileCheck pdf, FileCheck timesheet})> checkFiles(InvoiceRecord r) async {
    Future<FileCheck> one(String path, String hash) async {
      if (!r.isIssued || hash.isEmpty) return FileCheck.notIssued;
      if (path.isEmpty) return FileCheck.ok;
      if (!await File(path).exists()) return FileCheck.missing;
      return await sha256OfFile(path) == hash ? FileCheck.ok : FileCheck.changed;
    }

    return (
      pdf: await one(r.invoicePath, r.pdfSha256),
      timesheet: r.isCreditNote || r.timesheetPath.isEmpty
          ? FileCheck.ok
          : await one(r.timesheetPath, r.timesheetSha256),
    );
  }

  /// Makes an issued record's missing or changed files again from its
  /// snapshot. A file that comes out byte for byte as issued (same SHA-256)
  /// goes back in its place; otherwise the new copy is saved next to it with
  /// "(re-made)" in its name and the stored hash is left as it was. A
  /// changed file is first moved to `superseded/`. Returns what it did.
  Future<List<String>> restoreFiles(InvoiceRecord r) async {
    final snap = snapshotOf(r);
    if (r.imported) {
      throw StateError('${r.number} was imported, so Monthtally can\'t make its PDF again. '
          'Put the original file back at ${r.invoicePath}.');
    }
    if (!r.isIssued || snap == null) throw StateError('${r.number} is not issued.');
    final check = await checkFiles(r);
    final done = <String>[];
    Future<void> one(String path, String hash, FileCheck state, Uint8List bytes) async {
      if (state == FileCheck.ok || state == FileCheck.notIssued || path.isEmpty) return;
      if (state == FileCheck.changed) await _moveAside(path);
      if (sha256Hex(bytes) == hash) {
        await Directory(p.dirname(path)).create(recursive: true);
        await _writeAtomic(path, bytes);
        done.add('${p.basename(path)} restored exactly as issued.');
      } else {
        final ext = p.extension(path);
        final copy = '${p.withoutExtension(path)} (re-made)$ext';
        await _writeAtomic(copy, bytes);
        done.add('${p.basename(path)} couldn\'t be made byte for byte as issued; '
            'a new copy from the record is in ${p.basename(copy)}.');
      }
    }

    await one(r.invoicePath, r.pdfSha256, check.pdf,
        await buildInvoicePdf(snap.toDocument(), await fontLoader()));
    if (!r.isCreditNote) {
      await one(r.timesheetPath, r.timesheetSha256, check.timesheet, _timesheetBytes(snap));
    }
    return done;
  }

  Uint8List _timesheetBytes(InvoiceSnapshot snap, {bool draft = false}) => buildTimesheetXlsx(
        userName: snap.timesheetUserName,
        entries: snap.entries,
        people: snap.people,
        stamp: draft ? null : snap.issuedAt,
      );

  Future<void> _writeFiles(OutputFiles files,
      {required Uint8List timesheet, required Uint8List pdf}) async {
    await Directory(files.folder).create(recursive: true);
    await _keepOldCopies(files);
    await _writeAtomic(files.timesheet, timesheet);
    await _writeAtomic(files.invoice, pdf);
  }

  /// Moves one file to `superseded/<date_time>/` in its folder.
  Future<void> _moveAside(String path) async {
    final folder = p.dirname(path);
    final dir = await _newSupersededDir(folder);
    await File(path).rename(p.join(dir.path, p.basename(path)));
  }

  Future<Directory> _newSupersededDir(String folder) async {
    final stamp = DateFormat('yyyy-MM-dd_HHmmss', 'en_US').format(clock());
    var dir = Directory(p.join(folder, 'superseded', stamp));
    for (var n = 2; await dir.exists(); n++) {
      dir = Directory(p.join(folder, 'superseded', '${stamp}_$n'));
    }
    await dir.create(recursive: true);
    return dir;
  }

  /// Files already made are records: before they are made again, the old
  /// ones move to `superseded/<date_time>/` in the same folder. Nothing the
  /// app made is ever deleted.
  Future<void> _keepOldCopies(OutputFiles files) async {
    final old = [
      for (final path in [files.timesheet, files.invoice])
        if (await File(path).exists()) File(path),
    ];
    if (old.isEmpty) return;
    final dir = await _newSupersededDir(files.folder);
    for (final f in old) {
      await f.rename(p.join(dir.path, p.basename(f.path)));
    }
  }

  static Future<void> _writeAtomic(String path, Uint8List bytes) async {
    final tmp = File('$path.part');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(path);
  }

  /// Sends an issued invoice's two files (a credit note's PDF) to the
  /// configured Proton Drive folder, after checking they are as issued.
  /// Uploads an issued invoice's files as they are (nothing is made again).
  /// Temporary errors are tried again by themselves, after the waits in
  /// [uploadRetryDelays]; after a partial failure only the files that failed
  /// are sent again. [onStatus] hears about each retry.
  Future<UploadResult> upload(InvoiceRecord record,
      {void Function(String message)? onStatus}) async {
    if (!record.isIssued) {
      throw UploadException('${record.number} is a draft. Issue it before uploading.');
    }
    final files = [
      if (!record.isCreditNote && record.timesheetPath.isNotEmpty) record.timesheetPath,
      record.invoicePath,
    ];
    for (final f in files) {
      if (!await File(f).exists()) {
        throw UploadException(record.imported
            ? '${p.basename(f)} is missing. Put the original imported file back at $f.'
            : '${p.basename(f)} is missing. Use "Restore files" on the '
                'Invoices page to make it again from the record.');
      }
    }
    final check = await checkFiles(record);
    if (check.pdf == FileCheck.changed || check.timesheet == FileCheck.changed) {
      throw UploadException(record.imported
          ? 'The PDF of ${record.number} has changed since it was imported. Put the '
              'original file back at ${record.invoicePath}.'
          : 'A file of ${record.number} has changed since it was issued. '
              'Use "Restore files" on the Invoices page to put back the issued version.');
    }
    final client = snapshotOf(record)?.client ?? clientById(record.clientId);
    if (client == null) {
      throw UploadException('The client of ${record.number} was deleted.');
    }
    final remote = remoteFolderFor(settings, client, Period(record.year, record.month));
    final tool = await checkUploadTool();
    if (!tool.canUpload) throw UploadException(tool.message, state: tool.state);
    final up = uploader;
    var pending = files;
    var uploaded = 0, skipped = 0, bytes = 0;
    late UploadResult result;
    for (var attempt = 0;; attempt++) {
      String why;
      try {
        await up.ensureFolder(remote);
        final r = await up.upload(pending, remote);
        uploaded += r.uploaded;
        skipped += r.skipped;
        bytes += r.bytes;
        result = UploadResult(
            uploaded: uploaded, skipped: skipped, failures: r.failures, bytes: bytes);
        if (r.ok) break;
        why = r.failures.map((f) => f.error).join('; ');
        final temporary = r.failures.every((f) => !isPermanentUploadError(f.error));
        if (!temporary || attempt >= uploadRetryDelays.length) break;
        // Send again only what failed, when the summary names each file.
        final failed = r.failures.map((f) => f.name).toSet();
        final again = pending.where((f) => failed.contains(p.basename(f))).toList();
        if (again.length == r.failures.length) pending = again;
      } on UploadException catch (e) {
        if (!e.temporary || attempt >= uploadRetryDelays.length) {
          uploadErrors[record.number] = e.message;
          notifyListeners();
          rethrow;
        }
        why = e.message;
      }
      final delay = uploadRetryDelays[attempt];
      onStatus?.call('Upload failed ($why). Trying again in ${delay.inSeconds} s, '
          'try ${attempt + 2} of ${uploadRetryDelays.length + 1}…');
      await wait(delay);
    }
    if (result.ok) {
      uploadErrors.remove(record.number);
      record
        ..uploadedAt = clock()
        ..uploadedTo = remote;
      await _save();
    } else {
      uploadErrors[record.number] = result.failures
          .map((f) => f.name.isEmpty ? f.error : '${f.name}: ${f.error}')
          .join('; ');
      notifyListeners();
    }
    return result;
  }

  // ---- Import of old timesheets and invoices ----

  /// Reads an old Excel timesheet for the import preview, with a guess at
  /// the client and at who each User-column name is.
  Future<TimesheetImport> readTimesheetForImport(String path) async {
    final read = readTimesheetXlsx(await File(path).readAsBytes());
    return TimesheetImport(
      path: path,
      read: read,
      clientId: guessClientForTimesheet(data.clients, read),
      people: {for (final u in read.users) u: guessPerson(settings, u)},
    );
  }

  /// Reads an old invoice PDF for the import preview, with a guess at the
  /// client from its "Bill To" name. Currency falls back to the client's.
  Future<InvoiceImport> readInvoiceForImport(String path) async {
    final bytes = await File(path).readAsBytes();
    final i = InvoiceImport(
        path: path, bytes: bytes, read: readInvoicePdf(bytes, fileName: p.basename(path)));
    i.clientId = guessClientByName(data.clients, i.read.billTo);
    final client = i.clientId == null ? null : clientById(i.clientId!);
    if (i.currency.isEmpty && client != null) i.currency = client.currency;
    i.dueDate ??= i.issueDate == null ? null : dueDateFor(i.issueDate!, settings.paymentTermsDays);
    i.include = invoiceProblems(i).isEmpty && invoiceWarnings(i).isEmpty;
    return i;
  }

  /// How many rows of [t] are already in Monthtally, as it stands now.
  int importDuplicates(TimesheetImport t) {
    final clientId = t.clientId;
    if (clientId == null) return 0;
    final counts = countEntries(data.entries.where((e) => e.clientId == clientId));
    var dupes = 0;
    for (final r in t.rows) {
      final pid = t.people[r.user] ?? '';
      if (pid.startsWith(newPersonPrefix)) continue;
      final k = entryKey(clientId, r.date, pid, r.project, r.activity, r.comment, r.hours);
      final n = counts[k] ?? 0;
      if (n > 0) {
        counts[k] = n - 1;
        dupes++;
      }
    }
    return dupes;
  }

  /// What stops an invoice from being imported.
  List<String> invoiceProblems(InvoiceImport i) {
    final number = i.number.trim();
    return [
      if (number.isEmpty) 'It needs an invoice number.',
      if (number.isNotEmpty && invoiceByNumber(number) != null)
        '$number is already in Monthtally.',
      if (i.clientId == null || clientById(i.clientId!) == null) 'Pick the client.',
      if (i.period == null) 'Pick the month it bills.',
      if (i.issueDate == null) 'It needs the invoice date.',
      if (i.total == null || i.total! <= 0) 'It needs the total.',
      if (checkCurrencyCode(i.currency) != null) 'The currency should be a code such as INR.',
    ];
  }

  /// What to look at before importing an invoice (it can still be ticked).
  List<String> invoiceWarnings(InvoiceImport i) {
    final out = <String>[...i.read.warnings];
    if (i.read.looksLikeCreditNote) {
      out.add('This looks like a credit note. It would be added as an invoice.');
    }
    final clientId = i.clientId;
    final period = i.period;
    if (clientId != null && period != null) {
      final existing = invoiceFor(clientId, period);
      if (existing != null) {
        out.add('${period.label} already has ${existing.number} for this client.');
      }
      final hours = i.read.hours;
      if (hours != null) {
        final logged = round2(entriesFor(clientId, period).fold<double>(0, (s, e) => s + e.hours));
        if (logged > 0 && logged != hours) {
          out.add('The invoice says ${formatHours(hours)} hours; '
              '${formatHours(logged)} are logged for ${period.label}.');
        }
      }
    }
    return out;
  }

  /// Saves what the preview ticked: hours from timesheets (skipping rows
  /// that are already there), new people, projects and activities, and
  /// invoices as imported, locked records with their PDF copied into the
  /// invoices folder. A backup of the data file is made first.
  Future<ImportSummary> applyImport(
      List<TimesheetImport> timesheets, List<InvoiceImport> invoices) async {
    if (loadError != null) {
      throw StateError('Not imported: the data file could not be read ($loadError).');
    }
    final sheets = timesheets.where((t) => t.include).toList();
    final bills = invoices.where((i) => i.include).toList();
    for (final t in sheets) {
      if (t.clientId == null || clientById(t.clientId!) == null) {
        throw StateError('Pick the client for ${t.fileName}.');
      }
    }
    final numbers = <String>{};
    for (final i in bills) {
      final problems = invoiceProblems(i);
      if (problems.isNotEmpty) throw StateError('${i.fileName}: ${problems.first}');
      if (!numbers.add(i.number.trim())) {
        throw StateError('${i.number.trim()} is picked twice.');
      }
    }
    if (backups != null) {
      try {
        await backups!.backUp();
      } catch (e) {
        throw StateError('Not imported: the backup before the import failed ($e).');
      }
    }

    final summary = ImportSummary();
    final created = <String, String>{}; // lower-case name -> new person id
    final counts = countEntries(data.entries);
    for (final t in sheets) {
      final client = clientById(t.clientId!)!;
      for (final r in t.rows) {
        final choice = t.people[r.user] ?? '';
        if (choice.startsWith(newPersonPrefix)) {
          final name = choice.substring(newPersonPrefix.length).trim();
          final key = name.toLowerCase();
          if (!created.containsKey(key)) {
            Person? same;
            for (final x in settings.people) {
              if (x.name.toLowerCase() == key) same = x;
            }
            if (same != null) {
              created[key] = same.id;
            } else {
              final x = Person(name: name);
              settings.people.add(x);
              created[key] = x.id;
              summary.newPeople.add(name);
            }
          }
        }
        final pid = personIdFor(choice, created);
        final k = entryKey(client.id, r.date, pid, r.project, r.activity, r.comment, r.hours);
        final n = counts[k] ?? 0;
        if (n > 0) {
          counts[k] = n - 1;
          summary.duplicates++;
          continue;
        }
        final project = r.project.trim(), activity = r.activity.trim();
        if (project.isNotEmpty && !client.projects.contains(project)) {
          summary.newProjects.add(project);
        }
        if (activity.isNotEmpty && !settings.activities.contains(activity)) {
          summary.newActivities.add(activity);
        }
        final e = TimeEntry(
          clientId: client.id,
          date: r.date,
          hours: r.hours,
          description: r.comment.trim(),
          project: project,
          activity: activity,
          personId: pid,
        );
        data.entries.add(e);
        _remember(e);
        summary.entries++;
      }
    }

    for (final i in bills) {
      final client = clientById(i.clientId!)!;
      final period = i.period!;
      final number = i.number.trim();
      var path = outputFilesFor(outputDir, period, client, number).invoice;
      final hash = sha256Hex(i.bytes);
      final file = File(path);
      if (await file.exists() && await sha256OfFile(path) != hash) {
        // Something else is already there: keep it, and copy next to it.
        var n = 1;
        do {
          path = p.join(p.dirname(path),
              '${safeFileName(number)} (imported${n == 1 ? '' : ' $n'}).pdf');
          n++;
        } while (await File(path).exists() && await sha256OfFile(path) != hash);
      }
      if (!await File(path).exists()) {
        await Directory(p.dirname(path)).create(recursive: true);
        await _writeAtomic(path, i.bytes);
      }
      final issue = dateOnly(i.issueDate!);
      data.invoices.add(InvoiceRecord(
        number: number,
        clientId: client.id,
        year: period.year,
        month: period.month,
        issueDate: issue,
        dueDate: i.dueDate ?? dueDateFor(issue, settings.paymentTermsDays),
        currency: i.currency.trim().toUpperCase(),
        total: round2(i.total!),
        timesheetPath: '',
        invoicePath: path,
        status: InvoiceStatus.issued,
        issuedAt: issue,
        pdfSha256: hash,
        imported: true,
        importedFrom: i.fileName,
      ));
      summary.invoices++;
    }
    if (summary.entries > 0 || summary.invoices > 0 || summary.newPeople.isNotEmpty) {
      await _save();
    }
    return summary;
  }
}
