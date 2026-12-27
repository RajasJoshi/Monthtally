import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/app_controller.dart';
import 'package:monthtally/src/billing.dart';
import 'package:monthtally/src/models.dart';
import 'package:monthtally/src/store.dart';
import 'package:monthtally/src/upload/uploader.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';

class FakeUploader implements DriveUploader {
  final ensured = <String>[];
  final uploads = <(List<String>, String)>[];
  UploadResult result = const UploadResult(uploaded: 2, skipped: 0, failures: []);

  @override
  String get serviceName => 'Fake Drive';

  DriveStatus tool = const DriveStatus(DriveState.ready, 'proton-drive 0.9.0');
  int toolChecks = 0;

  @override
  Future<DriveStatus> checkTool() async {
    toolChecks++;
    return tool;
  }

  @override
  Future<DriveStatus> checkStatus(String remoteFolder) async =>
      const DriveStatus(DriveState.ready);

  @override
  Future<void> ensureFolder(String remoteFolder) async => ensured.add(remoteFolder);

  @override
  Future<void> signIn({void Function(Uri url)? onSignInUrl}) async {}

  @override
  Future<UploadResult> upload(List<String> localFiles, String remoteFolder) async {
    uploads.add((localFiles, remoteFolder));
    return result;
  }
}

void main() {
  late Directory dir;
  late MemoryStore store;
  late FakeUploader fake;
  late AppController c;
  const nov = Period(2026, 11);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('invoice_ctrl');
    store = MemoryStore();
    fake = FakeUploader();
    c = AppController(
      store: store,
      defaultOutputDir: p.join(dir.path, 'Invoices'),
      fontLoader: testFonts,
      uploaderFactory: (_) => fake,
      clock: () => DateTime(2026, 12, 3, 10),
    );
    await c.load();
    c.data.settings
      ..business = sampleBusiness()
      ..timesheetUserName = 'Sam'
      ..nextInvoiceNumber = 40;
    await c.saveClient(sampleClient());
    for (final e in sampleEntries('client1')) {
      await c.saveEntry(e);
    }
  });

  tearDown(() async => dir.delete(recursive: true));

  // p.join, so the expected paths use \ on Windows like the app does.
  String folder() => p.join(dir.path, 'Invoices', 'Example-Energy-Pvt.-Ltd', '2026-11');

  test('generate writes both files and carries on the numbering', () async {
    final r = await c.generate('client1', nov);
    expect(r.number, 'INV-000040');
    expect(r.issueDate, DateTime(2026, 12, 3));
    expect(r.dueDate, DateTime(2026, 12, 18));
    expect(r.total, 5040);
    expect(r.timesheetPath, p.join(folder(), 'Timesheet_November_2026.xlsx'));
    expect(r.invoicePath, p.join(folder(), 'INV-000040.pdf'));
    expect(File(r.invoicePath).readAsBytesSync().sublist(0, 4), '%PDF'.codeUnits);
    final sheet = Excel.decodeBytes(File(r.timesheetPath).readAsBytesSync())['Sheet1'];
    expect((sheet.cell(CellIndex.indexByString('C2')).value as TextCellValue).value.text, 'Sam');
    expect((sheet.cell(CellIndex.indexByString('F8')).value as DoubleCellValue).value, 10.5);
    expect(c.settings.nextInvoiceNumber, 41);
    expect(c.data.invoices, hasLength(1));
  });

  test('a chosen invoice date sets the due date (Net 15)', () async {
    final r = await c.generate('client1', nov, issueDate: DateTime(2026, 12, 5));
    expect(r.issueDate, DateTime(2026, 12, 5));
    expect(r.dueDate, DateTime(2026, 12, 20));
  });

  test('preview shows the next number without using it', () {
    final p = c.previewInvoice('client1', nov);
    expect(p.number, 'INV-000040');
    expect(p.issue, DateTime(2026, 12, 3));
    expect(p.due, DateTime(2026, 12, 18));
    expect(c.settings.nextInvoiceNumber, 40);
  });

  test('making the same month\'s draft again keeps its number and dates', () async {
    final first = await c.generate('client1', nov);
    await c.saveEntry(TimeEntry(clientId: 'client1', date: DateTime(2026, 11, 5), hours: 2));
    final again = await c.generate('client1', nov);
    expect(again.number, 'INV-000040');
    expect(again.issueDate, first.issueDate);
    expect(again.dueDate, first.dueDate);
    expect(again.total, 12.5 * 480);
    expect(c.data.invoices, hasLength(1));
    expect(c.settings.nextInvoiceNumber, 41);
  });

  test('another month gets the next number', () async {
    await c.generate('client1', nov);
    await c.saveEntry(TimeEntry(clientId: 'client1', date: DateTime(2026, 10, 4), hours: 1));
    expect((await c.generate('client1', const Period(2026, 10))).number, 'INV-000041');
  });

  test('no hours, no invoice, no number used', () async {
    await expectLater(c.generate('client1', const Period(2026, 9)), throwsStateError);
    expect(c.settings.nextInvoiceNumber, 40);
  });

  test('signature image from settings goes on the PDF', () async {
    final png = File('${dir.path}/sig.png')..writeAsBytesSync(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='));
    c.settings.signatureImagePath = png.path;
    final r = await c.generate('client1', nov);
    expect(File(r.invoicePath).lengthSync(), greaterThan(0));
  });

  test('a missing signature image stops the invoice with a clear message', () async {
    c.settings.signatureImagePath = '${dir.path}/gone.png';
    await expectLater(
        c.generate('client1', nov),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', contains('signature image'))));
    expect(c.settings.nextInvoiceNumber, 40);
  });

  test('new projects and activities become suggestions', () async {
    await c.saveEntry(TimeEntry(
        clientId: 'client1', date: DateTime(2026, 11, 6), hours: 1,
        project: 'Gamma', activity: 'Review'));
    expect(c.clientById('client1')!.projects, ['Alpha', 'Beta', 'Gamma']);
    expect(c.settings.activities, contains('Review'));
  });

  test('renaming a project renames it in that client\'s hours only', () async {
    final other = Client(id: 'other', name: 'Other Co', projects: ['Alpha']);
    await c.saveClient(other);
    await c.saveEntry(TimeEntry(clientId: 'other', date: DateTime(2026, 11, 2), hours: 1, project: 'Alpha'));
    final client = c.clientById('client1')!..projects = ['Alpha Labs', 'Beta'];
    await c.saveClient(client, renamedProjects: {'Alpha': 'Alpha Labs'});
    final mine = c.entriesFor('client1', nov).map((e) => e.project).toSet();
    expect(mine, {'Alpha Labs', 'Beta'});
    expect(c.entriesFor('other', nov).single.project, 'Alpha');
  });

  test('removing a project from the list keeps hours logged under it', () async {
    final client = c.clientById('client1')!..projects = ['Alpha'];
    await c.saveClient(client);
    expect(c.entriesFor('client1', nov).where((e) => e.project == 'Beta'), hasLength(2));
    final r = await c.generate('client1', nov);
    expect(r.total, 5040, reason: 'the invoice is one line for all projects');
  });

  test('upload creates the client/month folder, sends both files, records it', () async {
    final r = await c.issue(await c.generate('client1', nov));
    final result = await c.upload(r);
    expect(result.ok, isTrue);
    const remote = '/my-files/Invoices/Example-Energy-Pvt.-Ltd/2026-11';
    expect(fake.ensured, [remote]);
    expect(fake.uploads.single.$1, [r.timesheetPath, r.invoicePath]);
    expect(fake.uploads.single.$2, remote);
    expect(r.uploadedAt, DateTime(2026, 12, 3, 10));
    expect(r.uploadedTo, remote);
  });

  test('a failed upload is not recorded as uploaded', () async {
    final r = await c.issue(await c.generate('client1', nov));
    fake.result = const UploadResult(
        uploaded: 1, skipped: 0, failures: [UploadFailure('INV-000040.pdf', 'quota')]);
    final result = await c.upload(r);
    expect(result.ok, isFalse);
    expect(r.uploadedAt, isNull);
  });

  test('upload refuses when a file is gone', () async {
    final r = await c.issue(await c.generate('client1', nov));
    File(r.invoicePath).deleteSync();
    await expectLater(c.upload(r), throwsA(isA<UploadException>()));
    expect(fake.uploads, isEmpty);
  });

  test('fill weekdays adds Monday to Friday only, skipping days with hours', () async {
    final added = await c.fillWeekdays('client1', nov, 2, 'Yocto build',
        project: 'Beta', activity: 'Development');
    // November 2026 has 21 weekdays; 2, 3 and 4 Nov already have hours.
    expect(added, 18);
    final days = c.entriesFor('client1', nov);
    expect(days.every((e) => e.date.weekday <= DateTime.friday), isTrue);
    expect(days.last.project, 'Beta');
    expect(await c.fillWeekdays('client1', nov, 2, 'x'), 0);
  });

  test('a client with records is archived, never deleted', () async {
    await c.generate('client1', nov);
    expect(await c.removeClient('client1'), isTrue);
    expect(c.clients, isEmpty);
    expect(c.archivedClients.single.id, 'client1');
    expect(c.data.entries, hasLength(4), reason: 'hours are kept');
    expect(c.data.invoices, hasLength(1));
    await c.restoreClient('client1');
    expect(c.clients.single.id, 'client1');
  });

  test('a client with no hours or invoices is deleted', () async {
    await c.saveClient(Client(id: 'empty', name: 'Never used'));
    expect(await c.removeClient('empty'), isFalse);
    expect(c.clientById('empty'), isNull);
  });

  test('making a month again keeps the old files in superseded/', () async {
    final first = await c.generate('client1', nov);
    final oldPdf = File(first.invoicePath).readAsBytesSync();
    await c.saveEntry(TimeEntry(clientId: 'client1', date: DateTime(2026, 11, 5), hours: 2));
    final again = await c.generate('client1', nov);
    expect(again.invoicePath, first.invoicePath);
    final kept = Directory('${folder()}/superseded/2026-12-03_100000');
    expect(File('${kept.path}/INV-000040.pdf').readAsBytesSync(), oldPdf);
    expect(File('${kept.path}/Timesheet_November_2026.xlsx').existsSync(), isTrue);
    await c.generate('client1', nov);
    expect(Directory('${folder()}/superseded/2026-12-03_100000_2').existsSync(), isTrue,
        reason: 'a second remake in the same second gets its own folder');
  });

  test('the upload tool is checked once, and a too-old CLI stops the upload', () async {
    final r = await c.issue(await c.generate('client1', nov));
    await c.checkUploadTool();
    await c.checkUploadTool();
    expect(fake.toolChecks, 1);
    expect(c.toolStatus!.message, 'proton-drive 0.9.0');

    fake.tool = const DriveStatus(DriveState.toolTooOld, 'proton-drive 0.7.0 is too old');
    await c.checkUploadTool(force: true);
    await expectLater(
        c.upload(r),
        throwsA(isA<UploadException>()
            .having((e) => e.state, 'state', DriveState.toolTooOld)));
    expect(fake.uploads, isEmpty);
  });

  test('changing the program path checks the tool again', () async {
    await c.checkUploadTool();
    c.settings.protonCliPath = '/opt/proton/proton-drive';
    await c.checkUploadTool();
    expect(fake.toolChecks, 2);
  });

  test('everything is saved to the store', () async {
    await c.generate('client1', nov);
    final reloaded = await store.load();
    expect(reloaded.invoices.single.number, 'INV-000040');
    expect(reloaded.settings.nextInvoiceNumber, 41);
  });

  test('will not save over a data file it could not read', () async {
    final broken = AppController(
      store: _BrokenStore(),
      defaultOutputDir: dir.path,
      fontLoader: testFonts,
    );
    await broken.load();
    expect(broken.loadError, isNotNull);
    await expectLater(broken.saveClient(sampleClient()), throwsStateError);
  });
}

class _BrokenStore implements DataStore {
  @override
  String get location => 'broken';
  @override
  Future<AppData> load() async => throw const FormatException('bad file');
  @override
  Future<void> save(AppData data) async => fail('must not save');
  @override
  Future<void> keepCopy(String suffix) async => fail('must not copy');
}
