import 'dart:math';

/// Plain data classes and their JSON form.
///
/// Everything the app keeps lives in one [AppData] object that is saved as a
/// single JSON file (see `store.dart`).

String newId() {
  final rnd = Random.secure();
  final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final tail = List.generate(6, (_) => rnd.nextInt(36).toRadixString(36)).join();
  return '$stamp$tail';
}

/// Dates are stored without a time part, as `yyyy-MM-dd`.
String dateToJson(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime dateFromJson(String s) {
  final parts = s.split('-').map(int.parse).toList();
  return DateTime(parts[0], parts[1], parts[2]);
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

double _toDouble(Object? v, [double fallback = 0]) =>
    v is num ? v.toDouble() : fallback;

/// The person or business sending the invoice.
class BusinessDetails {
  BusinessDetails({
    this.name = '',
    this.address = '',
    this.email = '',
    this.phone = '',
    this.taxId = '',
    this.paymentDetails = '',
  });

  String name;
  String address;
  String email;
  String phone;

  /// GST, VAT or other tax registration number. Printed only when set.
  String taxId;

  /// Free text printed under "Payment details", e.g. bank name and account.
  String paymentDetails;

  Map<String, Object?> toJson() => {
        'name': name,
        'address': address,
        'email': email,
        'phone': phone,
        'taxId': taxId,
        'paymentDetails': paymentDetails,
      };

  factory BusinessDetails.fromJson(Map<String, Object?> j) => BusinessDetails(
        name: j['name'] as String? ?? '',
        address: j['address'] as String? ?? '',
        email: j['email'] as String? ?? '',
        phone: j['phone'] as String? ?? '',
        taxId: j['taxId'] as String? ?? '',
        paymentDetails: j['paymentDetails'] as String? ?? '',
      );
}

/// Conflict strategies the Proton Drive CLI accepts for files
/// (`filesystem upload --file-conflict-strategy`).
const protonFileConflictStrategies = [
  'create-new-revision',
  'skip',
  'rename',
  'replace',
];

/// Someone whose hours you enter besides your own, e.g. a colleague or a
/// subcontractor. You are not in this list: entries with no person are
/// yours. Their hourly rate is set per client (see [Client.personRates]),
/// because each client has its own currency.
class Person {
  Person({String? id, required this.name, this.archived = false}) : id = id ?? newId();

  final String id;
  String name;

  /// Hidden when adding hours, but kept with all their entries. A person
  /// with entries is archived, never deleted.
  bool archived;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'archived': archived};

  factory Person.fromJson(Map<String, Object?> j) => Person(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        archived: j['archived'] as bool? ?? false,
      );
}

/// Activities offered when you add hours. You can type others too.
const defaultActivities = ['Development', 'Support', 'Meeting'];

class Settings {
  Settings({
    BusinessDetails? business,
    this.invoiceTitle = 'TAX INVOICE',
    this.invoicePrefix = 'INV-',
    this.invoiceNumberDigits = 6,
    this.nextInvoiceNumber = 1,
    this.creditNotePrefix = 'CN-',
    this.nextCreditNoteNumber = 1,
    this.paymentTermsDays = 15,
    this.defaultCurrency = 'INR',
    this.timesheetUserName = '',
    List<String>? activities,
    this.signatureImagePath = '',
    this.outputDir = '',
    this.protonFolder = '/my-files/Invoices',
    this.protonSubfolders = true,
    this.protonCliPath = 'proton-drive',
    this.protonFileConflictStrategy = 'create-new-revision',
    this.invoiceNotes = '',
    List<Person>? people,
  })  : business = business ?? BusinessDetails(),
        activities = activities ?? List.of(defaultActivities),
        people = people ?? [];

  BusinessDetails business;

  /// Big heading at the top left of the invoice.
  String invoiceTitle;

  /// Invoice numbers look like `INV-000040`: prefix, then a running count
  /// padded to [invoiceNumberDigits] digits.
  String invoicePrefix;
  int invoiceNumberDigits;

  /// The number the next new invoice gets. Set it once to carry on from an
  /// older system (e.g. 40 after INV-000039).
  int nextInvoiceNumber;

  /// Credit notes have their own series, e.g. `CN-000001`, with the same
  /// number of digits as invoices.
  String creditNotePrefix;
  int nextCreditNoteNumber;

  /// Printed as "Net 15"; the due date is the invoice date plus this.
  int paymentTermsDays;

  /// Currency given to new clients (ISO 4217 code).
  String defaultCurrency;

  /// Name in the timesheet's User column. Empty means your business name.
  String timesheetUserName;

  /// Suggestions for the Activity column.
  List<String> activities;

  /// PNG or JPEG of your signature, put above "Authorized Signature".
  /// Empty means no signature image.
  String signatureImagePath;

  /// Where files are written. Empty means `<Documents>/Invoices`.
  String outputDir;

  /// Proton Drive folder the files go to.
  String protonFolder;

  /// Put files in `<folder>/<client>/<yyyy-MM>`, locally and on Proton Drive.
  bool protonSubfolders;

  /// Name or full path of the `proton-drive` program.
  String protonCliPath;

  /// What the CLI does when a file with the same name is already there.
  String protonFileConflictStrategy;

  /// Optional note under the totals. Empty prints nothing.
  String invoiceNotes;

  /// Other people whose hours you enter. You are not in the list.
  List<Person> people;

  List<Person> get activePeople => people.where((x) => !x.archived).toList();

  Person? personById(String id) {
    for (final x in people) {
      if (x.id == id) return x;
    }
    return null;
  }

  String get userNameForTimesheet =>
      timesheetUserName.trim().isNotEmpty ? timesheetUserName.trim() : business.name.trim();

  /// The name in the timesheet's User column: yours for an empty id.
  String nameOf(String personId) {
    if (personId.isEmpty) return userNameForTimesheet;
    final x = personById(personId);
    return x == null || x.name.trim().isEmpty ? userNameForTimesheet : x.name.trim();
  }

  Map<String, Object?> toJson() => {
        'business': business.toJson(),
        'invoiceTitle': invoiceTitle,
        'invoicePrefix': invoicePrefix,
        'invoiceNumberDigits': invoiceNumberDigits,
        'nextInvoiceNumber': nextInvoiceNumber,
        'creditNotePrefix': creditNotePrefix,
        'nextCreditNoteNumber': nextCreditNoteNumber,
        'paymentTermsDays': paymentTermsDays,
        'defaultCurrency': defaultCurrency,
        'timesheetUserName': timesheetUserName,
        'activities': activities,
        'signatureImagePath': signatureImagePath,
        'outputDir': outputDir,
        'protonFolder': protonFolder,
        'protonSubfolders': protonSubfolders,
        'protonCliPath': protonCliPath,
        'protonFileConflictStrategy': protonFileConflictStrategy,
        'invoiceNotes': invoiceNotes,
        'people': people.map((x) => x.toJson()).toList(),
      };

  factory Settings.fromJson(Map<String, Object?> j) {
    final strategy = j['protonFileConflictStrategy'] as String?;
    int i(String k, int d) => (j[k] as num?)?.toInt() ?? d;
    return Settings(
      business: j['business'] is Map
          ? BusinessDetails.fromJson((j['business'] as Map).cast())
          : null,
      invoiceTitle: j['invoiceTitle'] as String? ?? 'TAX INVOICE',
      invoicePrefix: j['invoicePrefix'] as String? ?? 'INV-',
      invoiceNumberDigits: i('invoiceNumberDigits', 6).clamp(1, 12),
      nextInvoiceNumber: i('nextInvoiceNumber', 1).clamp(1, 1 << 40),
      creditNotePrefix: j['creditNotePrefix'] as String? ?? 'CN-',
      nextCreditNoteNumber: i('nextCreditNoteNumber', 1).clamp(1, 1 << 40),
      paymentTermsDays: i('paymentTermsDays', 15),
      defaultCurrency: j['defaultCurrency'] as String? ?? 'INR',
      timesheetUserName: j['timesheetUserName'] as String? ?? '',
      activities: j['activities'] is List
          ? (j['activities'] as List).whereType<String>().toList()
          : null,
      signatureImagePath: j['signatureImagePath'] as String? ?? '',
      outputDir: j['outputDir'] as String? ?? '',
      protonFolder: j['protonFolder'] as String? ?? '/my-files/Invoices',
      protonSubfolders: j['protonSubfolders'] as bool? ?? true,
      protonCliPath: j['protonCliPath'] as String? ?? 'proton-drive',
      protonFileConflictStrategy:
          protonFileConflictStrategies.contains(strategy)
              ? strategy!
              : 'create-new-revision',
      invoiceNotes: j['invoiceNotes'] as String? ?? '',
      people: j['people'] is List
          ? (j['people'] as List)
              .whereType<Map>()
              .map((m) => Person.fromJson(m.cast()))
              .toList()
          : null,
    );
  }
}

class Client {
  Client({
    String? id,
    required this.name,
    this.address = '',
    this.email = '',
    this.currency = 'INR',
    this.hourlyRate = 0,
    this.taxLabel = '',
    this.taxRatePercent = 0,
    this.reference = '',
    this.itemName = 'Software Development',
    List<String>? projects,
    this.archived = false,
    Map<String, double>? personRates,
  })  : id = id ?? newId(),
        projects = projects ?? [],
        personRates = personRates ?? {};

  final String id;
  String name;
  String address;
  String email;

  /// ISO 4217 code, e.g. INR, GBP, EUR, USD.
  String currency;
  double hourlyRate;

  /// e.g. "GST" or "VAT". No tax line is printed when the rate is 0.
  String taxLabel;
  double taxRatePercent;

  /// Purchase order or contract reference, printed on the invoice if set.
  String reference;

  /// The invoice's one line item, e.g. "Software Development". The subject
  /// reads "`<item>` work done for `<Month yyyy>`".
  String itemName;

  /// Projects you log hours against for this client (Project column).
  List<String> projects;

  /// Hidden from the timesheet and client list, but kept with all its hours
  /// and invoices. A client with records is archived, never deleted.
  bool archived;

  /// Hourly rate for each other person (by [Person.id]) on this client's
  /// work, in this client's currency. Anyone without one, you included, is
  /// billed at [hourlyRate].
  Map<String, double> personRates;

  double rateFor(String personId) =>
      personId.isEmpty ? hourlyRate : personRates[personId] ?? hourlyRate;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'address': address,
        'email': email,
        'currency': currency,
        'hourlyRate': hourlyRate,
        'taxLabel': taxLabel,
        'taxRatePercent': taxRatePercent,
        'reference': reference,
        'itemName': itemName,
        'projects': projects,
        'archived': archived,
        if (personRates.isNotEmpty) 'personRates': personRates,
      };

  factory Client.fromJson(Map<String, Object?> j) => Client(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        address: j['address'] as String? ?? '',
        email: j['email'] as String? ?? '',
        currency: j['currency'] as String? ?? 'INR',
        hourlyRate: _toDouble(j['hourlyRate']),
        taxLabel: j['taxLabel'] as String? ?? '',
        taxRatePercent: _toDouble(j['taxRatePercent']),
        reference: j['reference'] as String? ?? '',
        itemName: j['itemName'] as String? ?? 'Software Development',
        projects: j['projects'] is List
            ? (j['projects'] as List).whereType<String>().toList()
            : null,
        archived: j['archived'] as bool? ?? false,
        personRates: j['personRates'] is Map
            ? {
                for (final e in (j['personRates'] as Map).entries)
                  if (e.key is String && e.value is num) e.key as String: (e.value as num).toDouble(),
              }
            : null,
      );
}

class TimeEntry {
  TimeEntry({
    String? id,
    required this.clientId,
    required DateTime date,
    required this.hours,
    this.description = '',
    this.project = '',
    this.activity = '',
    this.personId = '',
  })  : id = id ?? newId(),
        date = dateOnly(date);

  final String id;
  String clientId;
  DateTime date;
  double hours;

  /// The timesheet's Comment column.
  String description;
  String project;
  String activity;

  /// Who did the work ([Person.id]); empty means you.
  String personId;

  Map<String, Object?> toJson() => {
        'id': id,
        'clientId': clientId,
        'date': dateToJson(date),
        'hours': hours,
        'description': description,
        'project': project,
        'activity': activity,
        if (personId.isNotEmpty) 'personId': personId,
      };

  factory TimeEntry.fromJson(Map<String, Object?> j) => TimeEntry(
        id: j['id'] as String,
        clientId: j['clientId'] as String,
        date: dateFromJson(j['date'] as String),
        hours: _toDouble(j['hours']),
        description: j['description'] as String? ?? '',
        project: j['project'] as String? ?? '',
        activity: j['activity'] as String? ?? '',
        personId: j['personId'] as String? ?? '',
      );
}

/// An invoice, or a credit note that cancels one.
enum InvoiceKind { invoice, creditNote }

/// A draft can be made again or discarded. Once issued, an invoice is locked:
/// its contents are fixed in [InvoiceRecord.snapshot], its files are kept
/// with their SHA-256, and it is corrected only by a credit note.
enum InvoiceStatus { draft, issued }

/// One invoice or credit note the app has made: which client and month, its
/// number, where its files are and, once issued, what it says.
class InvoiceRecord {
  InvoiceRecord({
    required this.number,
    required this.clientId,
    required this.year,
    required this.month,
    required DateTime issueDate,
    required DateTime dueDate,
    required this.currency,
    required this.total,
    required this.timesheetPath,
    required this.invoicePath,
    this.uploadedAt,
    this.uploadedTo = '',
    this.kind = InvoiceKind.invoice,
    this.status = InvoiceStatus.draft,
    this.issuedAt,
    this.snapshot,
    this.pdfSha256 = '',
    this.timesheetSha256 = '',
    this.creditFor = '',
    this.creditedBy = '',
    this.migrated = false,
    this.imported = false,
    this.importedFrom = '',
  })  : issueDate = dateOnly(issueDate),
        dueDate = dateOnly(dueDate);

  final String number;
  final String clientId;
  final int year;
  final int month;
  DateTime issueDate;
  DateTime dueDate;
  String currency;
  double total;

  /// Empty for a credit note, which has no timesheet.
  String timesheetPath;
  String invoicePath;

  /// When the files last went to Proton Drive, if ever.
  DateTime? uploadedAt;
  String uploadedTo;

  InvoiceKind kind;
  InvoiceStatus status;

  /// When it was issued (date and time).
  DateTime? issuedAt;

  /// Everything printed on it, fixed when it was issued (JSON, see
  /// `locking.dart`). Null for a draft.
  Map<String, Object?>? snapshot;

  /// SHA-256 of the files as issued, in hex.
  String pdfSha256;
  String timesheetSha256;

  /// For a credit note: the invoice number it cancels.
  String creditFor;

  /// For an invoice: the credit note that cancelled it, if any.
  String creditedBy;

  /// Issued before invoices were locked: the app took its snapshot when it
  /// moved your data to the new format, from the data at that time.
  bool migrated;

  /// Made before Monthtally (e.g. in Zoho) and imported: issued and locked,
  /// with the original PDF kept, and no snapshot, so it can't be made again
  /// or get a credit note from the app.
  bool imported;

  /// The name of the file it was imported from.
  String importedFrom;

  bool get isDraft => status == InvoiceStatus.draft;
  bool get isIssued => status == InvoiceStatus.issued;
  bool get isCreditNote => kind == InvoiceKind.creditNote;

  /// An issued invoice that no credit note has cancelled.
  bool get isActiveInvoice => !isCreditNote && creditedBy.isEmpty;

  Map<String, Object?> toJson() => {
        'number': number,
        'kind': kind.name,
        'status': status.name,
        'clientId': clientId,
        'year': year,
        'month': month,
        'issueDate': dateToJson(issueDate),
        'dueDate': dateToJson(dueDate),
        'currency': currency,
        'total': total,
        'timesheetPath': timesheetPath,
        'invoicePath': invoicePath,
        'uploadedAt': uploadedAt?.toUtc().toIso8601String(),
        'uploadedTo': uploadedTo,
        'issuedAt': issuedAt?.toUtc().toIso8601String(),
        'snapshot': snapshot,
        'pdfSha256': pdfSha256,
        'timesheetSha256': timesheetSha256,
        'creditFor': creditFor,
        'creditedBy': creditedBy,
        'migrated': migrated,
        if (imported) 'imported': true,
        if (imported) 'importedFrom': importedFrom,
      };

  factory InvoiceRecord.fromJson(Map<String, Object?> j) {
    DateTime? time(String k) =>
        j[k] is String ? DateTime.tryParse(j[k] as String)?.toLocal() : null;
    return InvoiceRecord(
      number: j['number'] as String,
      kind: InvoiceKind.values.asNameMap()[j['kind']] ?? InvoiceKind.invoice,
      status: InvoiceStatus.values.asNameMap()[j['status']] ?? InvoiceStatus.draft,
      clientId: j['clientId'] as String,
      year: (j['year'] as num).toInt(),
      month: (j['month'] as num).toInt(),
      issueDate: dateFromJson(j['issueDate'] as String),
      dueDate: dateFromJson(j['dueDate'] as String),
      currency: j['currency'] as String? ?? 'INR',
      total: _toDouble(j['total']),
      timesheetPath: j['timesheetPath'] as String? ?? '',
      invoicePath: j['invoicePath'] as String? ?? '',
      uploadedAt: time('uploadedAt'),
      uploadedTo: j['uploadedTo'] as String? ?? '',
      issuedAt: time('issuedAt'),
      snapshot: j['snapshot'] is Map ? (j['snapshot'] as Map).cast<String, Object?>() : null,
      pdfSha256: j['pdfSha256'] as String? ?? '',
      timesheetSha256: j['timesheetSha256'] as String? ?? '',
      creditFor: j['creditFor'] as String? ?? '',
      creditedBy: j['creditedBy'] as String? ?? '',
      migrated: j['migrated'] as bool? ?? false,
      imported: j['imported'] as bool? ?? false,
      importedFrom: j['importedFrom'] as String? ?? '',
    );
  }
}

/// Everything the app keeps, saved as one JSON file.
class AppData {
  AppData({
    Settings? settings,
    List<Client>? clients,
    List<TimeEntry>? entries,
    List<InvoiceRecord>? invoices,
  })  : settings = settings ?? Settings(),
        clients = clients ?? [],
        entries = entries ?? [],
        invoices = invoices ?? [];

  /// 2: invoices have a status (draft or issued), issued ones a snapshot and
  /// file hashes, and there are credit notes. Version 1 files are moved over
  /// when the app loads them (see `locking.dart`).
  /// 3: other people (Settings.people), each entry's person and per-person
  /// rates on clients. Older files need no change: their entries are yours.
  /// 4: imported invoices (InvoiceRecord.imported). Older files need no
  /// change; the bump only stops an older app from opening the file.
  static const formatVersion = 4;

  /// The format version of the file this was read from.
  int loadedFormatVersion = formatVersion;

  Settings settings;
  List<Client> clients;
  List<TimeEntry> entries;
  List<InvoiceRecord> invoices;

  Map<String, Object?> toJson() => {
        'formatVersion': formatVersion,
        'settings': settings.toJson(),
        'clients': clients.map((c) => c.toJson()).toList(),
        'entries': entries.map((e) => e.toJson()).toList(),
        'invoices': invoices.map((i) => i.toJson()).toList(),
      };

  factory AppData.fromJson(Map<String, Object?> j) {
    final version = (j['formatVersion'] as num?)?.toInt() ?? 1;
    if (version > formatVersion) {
      throw FormatException(
          'This data file was written by a newer version of the app '
          '(format $version). Update the app to open it.');
    }
    List<T> list<T>(String key, T Function(Map<String, Object?>) f) =>
        (j[key] as List? ?? const [])
            .whereType<Map>()
            .map((m) => f(m.cast()))
            .toList();
    return AppData(
      settings: j['settings'] is Map
          ? Settings.fromJson((j['settings'] as Map).cast())
          : null,
      clients: list('clients', Client.fromJson),
      entries: list('entries', TimeEntry.fromJson),
      invoices: list('invoices', InvoiceRecord.fromJson),
    )..loadedFormatVersion = version;
  }
}
