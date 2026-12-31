import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;

import 'app_controller.dart';
import 'backups.dart';
import 'billing.dart';
import 'export/invoice_pdf.dart';
import 'import/invoice_import.dart';
import 'import/timesheet_import.dart';
import 'locking.dart';
import 'models.dart';
import 'store.dart';
import 'upload/uploader.dart';

/// Set this to a folder to make the app check itself instead of starting
/// normally. The release workflow does this with each packaged build, so a
/// build that can't load its fonts, write the files or start its window
/// fails before it reaches a release.
const selfTestEnv = 'MONTHTALLY_SELF_TEST';

/// Name of the report written into the self-test folder.
const selfTestReportName = 'self-test.json';

/// The self-test never talks to Proton Drive or runs the CLI.
class OfflineUploader implements DriveUploader {
  @override
  String get serviceName => 'Proton Drive (offline self-test)';
  @override
  Future<DriveStatus> checkTool() async => const DriveStatus(DriveState.ready);
  @override
  Future<DriveStatus> checkStatus(String remoteFolder) async => const DriveStatus(DriveState.ready);
  @override
  Future<void> signIn({void Function(Uri url)? onSignInUrl}) async {}
  @override
  Future<void> ensureFolder(String remoteFolder) async {}
  @override
  Future<UploadResult> upload(List<String> localFiles, String remoteFolder) =>
      throw UploadException('The self-test does not upload.');
}

/// A controller whose data and files all live under [out], with made-up data.
AppController selfTestController(
  Directory out, {
  required Future<InvoiceFonts> Function() fontLoader,
}) => AppController(
  store: JsonFileStore(File(p.join(out.path, 'data', 'monthtally_data.json'))),
  backups: Backups(File(p.join(out.path, 'data', 'monthtally_data.json'))),
  defaultOutputDir: p.join(out.path, 'Invoices'),
  fontLoader: fontLoader,
  uploaderFactory: (_) => OfflineUploader(),
  clock: () => DateTime(2026, 12, 3, 10),
);

/// Logs made-up hours, makes the November timesheet and invoice, and reads
/// both back, plus the saved data file. Returns the checks that ran; throws
/// [StateError] on the first one that fails.
Future<List<String>> runSelfChecks(AppController c, Directory out) async {
  final checks = <String>[];
  void check(bool ok, String what) {
    if (!ok) throw StateError('Self-test failed: $what');
    checks.add(what);
  }

  await c.load();
  check(c.loadError == null, 'data file loads');
  c.settings
    ..business = BusinessDetails(name: 'Sample Consultant', address: '1 Example Lane')
    ..timesheetUserName = 'Sample'
    ..nextInvoiceNumber = 40;
  final client = Client(
    id: 'selftest',
    name: 'Example Client Ltd.',
    address: 'Example Street',
    currency: 'INR',
    hourlyRate: 480,
    itemName: 'Software Development',
    projects: ['Alpha'],
  );
  await c.saveClient(client);
  for (final (day, hours) in [(2, 7.5), (3, 3.0)]) {
    await c.saveEntry(
      TimeEntry(
        clientId: client.id,
        date: DateTime(2026, 11, day),
        hours: hours,
        project: 'Alpha',
        activity: 'Development',
        description: 'Self-test',
      ),
    );
  }

  // Someone else's hour at their own rate, on the same one-line invoice.
  final helper = Person(name: 'Helper');
  await c.savePerson(helper, rates: {client.id: 600});
  await c.saveEntry(TimeEntry(
    clientId: client.id,
    date: DateTime(2026, 11, 4),
    hours: 1,
    project: 'Alpha',
    activity: 'Support',
    description: 'Self-test',
    personId: helper.id,
  ));

  final draft = await c.generate(client.id, const Period(2026, 11));
  check(draft.isDraft, 'draft made');
  final r = await c.issue(draft);
  check(r.isIssued && r.snapshot != null, 'invoice issued with a snapshot');
  check(r.number == 'INV-000040', 'invoice number INV-000040');
  check(r.total == 5640, 'total 10.5 h x 480 + 1 h x 600 = 5640');

  final pdf = File(r.invoicePath);
  check(pdf.existsSync(), 'invoice PDF written');
  final pdfBytes = pdf.readAsBytesSync();
  check(utf8.decode(pdfBytes.sublist(0, 5), allowMalformed: true) == '%PDF-', 'invoice is a PDF');
  check(latin1.decode(pdfBytes).contains('Ubuntu'), 'invoice embeds the Ubuntu font');

  final xlsx = File(r.timesheetPath);
  check(xlsx.existsSync(), 'timesheet written');
  final sheet = Excel.decodeBytes(xlsx.readAsBytesSync())['Sheet1'];
  check(sheet.maxRows >= 3, 'timesheet has rows');
  final header = [for (final cell in sheet.row(0)) cell?.value?.toString()];
  check(
    header.join(',') == 'Project,Date,User,Activity,Comment,Hours',
    'timesheet has the six columns',
  );
  final users = [for (var i = 1; i < sheet.maxRows; i++) sheet.row(i)[2]?.value?.toString()];
  check(users.contains('Sample') && users.contains('Helper'), 'timesheet shows each person');

  final read = readInvoicePdf(pdfBytes, fileName: p.basename(r.invoicePath));
  check(read.number == r.number && read.total == r.total && read.billTo == client.name,
      'import reads the invoice PDF back');
  final rows = readTimesheetXlsx(xlsx.readAsBytesSync()).rows;
  check(rows.length == 3 && rows.fold<double>(0, (s, x) => s + x.hours) == 11.5,
      'import reads the Excel timesheet back');

  final files = await c.checkFiles(r);
  check(files.pdf == FileCheck.ok && files.timesheet == FileCheck.ok,
      'issued files match their stored SHA-256');

  final backup = await c.backUpNow();
  check(backup != null && backup.existsSync(), 'backup of the data file made');
  final listed = await c.backups!.list();
  await c.restoreBackup(listed.first);
  check(c.data.invoices.any((x) => x.number == r.number), 'backup restores');

  final saved = await JsonFileStore(File(c.store.location)).load();
  check(saved.clients.any((x) => x.id == client.id), 'client saved to the data file');
  check(saved.invoices.any((x) => x.number == r.number), 'invoice record saved');
  return checks;
}

/// Writes the self-test report as JSON.
void writeSelfTestReport(
  Directory out, {
  required bool ok,
  required List<String> checks,
  String? error,
}) {
  out.createSync(recursive: true);
  File(p.join(out.path, selfTestReportName)).writeAsStringSync(
    const JsonEncoder.withIndent('  ')
        .convert({'ok': ok, 'os': Platform.operatingSystem, 'checks': checks, 'error': ?error}),
  );
}
