import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/app_controller.dart';
import 'package:monthtally/src/billing.dart';
import 'package:monthtally/src/export/invoice_pdf.dart';
import 'package:monthtally/src/locking.dart';
import 'package:monthtally/src/models.dart';
import 'package:monthtally/src/store.dart';
import 'package:monthtally/src/upload/uploader.dart';
import 'package:path/path.dart' as p;

import 'app_controller_test.dart' show FakeUploader;
import 'helpers.dart';

void main() {
  const nov = Period(2026, 11);
  late Directory dir;
  late MemoryStore store;
  late FakeUploader fake;
  late AppController c;
  var now = DateTime(2026, 12, 3, 10);

  AppController controller(DataStore s) => AppController(
        store: s,
        defaultOutputDir: p.join(dir.path, 'Invoices'),
        fontLoader: testFonts,
        uploaderFactory: (_) => fake,
        clock: () => now,
      );

  setUp(() async {
    now = DateTime(2026, 12, 3, 10);
    dir = await Directory.systemTemp.createTemp('mt_lock');
    store = MemoryStore();
    fake = FakeUploader();
    c = controller(store);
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

  /// Text of a PDF via pdftotext, or null when it isn't installed (CI has it).
  Future<String?> textOf(String path) async {
    try {
      final tool = Platform.environment['MONTHTALLY_PDFTOTEXT'] ?? 'pdftotext';
      final r = await Process.run(tool, ['-enc', 'UTF-8', path, '-'], stdoutEncoding: utf8);
      return r.exitCode == 0 ? r.stdout as String : null;
    } on ProcessException {
      return null;
    }
  }

  group('issuing', () {
    test('a draft says DRAFT; issuing locks it, fixes a snapshot and stores hashes', () async {
      final draft = await c.generate('client1', nov);
      expect(draft.isDraft, isTrue);
      expect(draft.snapshot, isNull);
      final draftText = await textOf(draft.invoicePath);
      if (draftText != null) expect(draftText, contains('DRAFT'));

      final issued = await c.issue(draft);
      expect(issued.isIssued, isTrue);
      expect(issued.issuedAt, DateTime(2026, 12, 3, 10));
      expect(issued.pdfSha256, await sha256OfFile(issued.invoicePath));
      expect(issued.timesheetSha256, await sha256OfFile(issued.timesheetPath));
      final snap = c.snapshotOf(issued)!;
      expect(snap.number, 'INV-000040');
      expect(snap.client.name, 'Example Energy Pvt. Ltd.');
      expect(snap.client.hourlyRate, 480);
      expect(snap.entries, hasLength(4));
      expect(snap.totals.total, 5040);
      expect((issued.snapshot!['totals'] as Map)['total'], 5040);
      final superseded = Directory(p.join(p.dirname(issued.invoicePath), 'superseded'));
      expect(superseded.listSync(recursive: true).whereType<File>().map((f) => p.basename(f.path)),
          containsAll(['INV-000040.pdf', 'Timesheet_November_2026.xlsx']),
          reason: 'the draft files are kept, not deleted');
      final issuedText = await textOf(issued.invoicePath);
      if (issuedText != null) {
        expect(issuedText, isNot(contains('DRAFT')));
        expect(issuedText, contains('Invoice# INV-000040'));
      }
    });

    test('an issued month is locked: no remake, no second issue', () async {
      final r = await c.issue(await c.generate('client1', nov));
      await expectLater(c.generate('client1', nov), throwsA(isA<StateError>()
          .having((e) => e.message, 'message', contains('credit note'))));
      await expectLater(c.issue(r), throwsStateError);
      expect(c.settings.nextInvoiceNumber, 41);
    });

    test('later changes to the client, rate, address or settings leave it as issued', () async {
      final r = await c.issue(await c.generate('client1', nov));
      final hash = r.pdfSha256;
      final client = c.clientById('client1')!
        ..name = 'Renamed Ltd'
        ..hourlyRate = 999
        ..address = 'Somewhere else';
      await c.saveClient(client);
      c.settings.business.address = 'New address';
      c.settings.invoiceTitle = 'INVOICE';
      final snap = c.snapshotOf(r)!;
      expect(snap.client.name, 'Example Energy Pvt. Ltd.');
      expect(snap.totals.total, 5040);
      expect(snap.title, 'TAX INVOICE');
      expect(c.clientNameOf(r), 'Example Energy Pvt. Ltd.');
      expect(await sha256OfFile(r.invoicePath), hash);
    });

    test('the same snapshot always gives the same PDF bytes', () async {
      final r = await c.issue(await c.generate('client1', nov));
      final again = await buildInvoicePdf(c.snapshotOf(r)!.toDocument(), await testFonts());
      expect(sha256Hex(again), r.pdfSha256);
    });
  });

  group('numbers', () {
    test('the newest draft can be discarded and gives its number back', () async {
      final d = await c.generate('client1', nov);
      await c.discardDraft(d);
      expect(c.data.invoices, isEmpty);
      expect(c.settings.nextInvoiceNumber, 40);
      expect(File(d.invoicePath).existsSync(), isFalse);
      final kept = Directory(p.join(p.dirname(d.invoicePath), 'superseded'))
          .listSync(recursive: true)
          .whereType<File>();
      expect(kept, hasLength(2), reason: 'discarded draft files are moved, not deleted');
    });

    test('an older draft can\'t be discarded once a later number is out', () async {
      final older = await c.generate('client1', nov);
      await c.saveEntry(TimeEntry(clientId: 'client1', date: DateTime(2026, 10, 6), hours: 1));
      await c.generate('client1', const Period(2026, 10));
      expect(() => c.checkCanDiscard(older), throwsStateError);
      await expectLater(c.discardDraft(older), throwsStateError);
      expect(c.data.invoices, hasLength(2));
    });

    test('an issued invoice is never discarded', () async {
      final r = await c.issue(await c.generate('client1', nov));
      await expectLater(c.discardDraft(r), throwsStateError);
      expect(c.data.invoices, hasLength(1));
    });

    test('a number in use is never given out again, even if Settings is set back', () async {
      await c.issue(await c.generate('client1', nov));
      c.settings.nextInvoiceNumber = 39;
      await c.saveEntry(TimeEntry(clientId: 'client1', date: DateTime(2026, 10, 6), hours: 1));
      c.settings.nextInvoiceNumber = 40;
      final next = await c.generate('client1', const Period(2026, 10));
      expect(next.number, 'INV-000041');
      expect(c.settings.nextInvoiceNumber, 42);
    });
  });

  group('credit notes', () {
    test('a credit note cancels the invoice and the month can be invoiced again', () async {
      final inv = await c.issue(await c.generate('client1', nov));
      now = DateTime(2026, 12, 10, 9, 30);
      final cn = await c.creditNote(inv, reason: 'Wrong hours');
      expect(cn.number, 'CN-000001');
      expect(cn.isCreditNote && cn.isIssued, isTrue);
      expect(cn.creditFor, 'INV-000040');
      expect(cn.total, 5040);
      expect(cn.issueDate, DateTime(2026, 12, 10));
      expect(cn.timesheetPath, '');
      expect(p.basename(cn.invoicePath), 'CN-000001.pdf');
      expect(cn.pdfSha256, await sha256OfFile(cn.invoicePath));
      expect(inv.creditedBy, 'CN-000001');
      expect(c.snapshotOf(cn)!.reason, 'Wrong hours');
      expect(c.invoiceFor('client1', nov), isNull);
      expect(c.invoicesFor('client1', nov), hasLength(2));
      expect(c.settings.nextCreditNoteNumber, 2);

      final fixed = await c.generate('client1', nov);
      expect(fixed.number, 'INV-000041');
      expect(File(inv.invoicePath).existsSync(), isTrue,
          reason: 'the cancelled invoice keeps its own file');
    });

    test('only an issued invoice gets one credit note', () async {
      final draft = await c.generate('client1', nov);
      await expectLater(c.creditNote(draft), throwsStateError);
      final inv = await c.issue(draft);
      final cn = await c.creditNote(inv);
      await expectLater(c.creditNote(inv), throwsStateError);
      await expectLater(c.creditNote(cn), throwsStateError);
    });

    test('a credit note PDF says CREDIT NOTE and names the invoice', () async {
      final inv = await c.issue(await c.generate('client1', nov));
      final snap = InvoiceSnapshot.creditNoteFor(c.snapshotOf(inv)!,
          number: 'CN-000001', issueDate: DateTime(2026, 12, 10), issuedAt: now);
      final doc = snap.toDocument();
      expect(doc.title, 'CREDIT NOTE');
      expect(doc.numberLabel, 'Credit Note#');
      expect(doc.balanceLabel, 'Credit Total');
      expect(doc.subject, 'Credit for INV-000040: Software Development work done for November 2026');
      expect(doc.infoRows, contains(('Invoice#', 'INV-000040')));
    });

    test('a credit note uploads its PDF only', () async {
      final cn = await c.creditNote(await c.issue(await c.generate('client1', nov)));
      final result = await c.upload(cn);
      expect(result.ok, isTrue);
      expect(fake.uploads.single.$1, [cn.invoicePath]);
    });
  });

  group('hours and files after issue', () {
    test('editing hours in an invoiced month is detected', () async {
      final inv = await c.issue(await c.generate('client1', nov));
      expect(c.issuedInvoiceCovering('client1', DateTime(2026, 11, 20))?.number, 'INV-000040');
      expect(c.issuedInvoiceCovering('client1', DateTime(2026, 12, 1)), isNull);
      expect(c.hoursChangedSinceIssue(inv), isNull);
      await c.saveEntry(TimeEntry(clientId: 'client1', date: DateTime(2026, 11, 20), hours: 2));
      expect(c.hoursChangedSinceIssue(inv), (issued: 10.5, now: 12.5));
      expect(c.snapshotOf(inv)!.totals.totalHours, 10.5, reason: 'the invoice is unchanged');
    });

    test('drafts are not uploaded', () async {
      final d = await c.generate('client1', nov);
      await expectLater(c.upload(d), throwsA(isA<UploadException>()));
      expect(fake.uploads, isEmpty);
    });

    test('a changed file stops the upload; restoring puts back the issued PDF', () async {
      final inv = await c.issue(await c.generate('client1', nov));
      File(inv.invoicePath).writeAsStringSync('edited by hand');
      expect((await c.checkFiles(inv)).pdf, FileCheck.changed);
      await expectLater(c.upload(inv), throwsA(isA<UploadException>()));
      final done = await c.restoreFiles(inv);
      expect(done.single, contains('restored exactly'));
      expect((await c.checkFiles(inv)).pdf, FileCheck.ok);
      final aside = Directory(p.join(p.dirname(inv.invoicePath), 'superseded'))
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.readAsStringSync(encoding: latin1) == 'edited by hand');
      expect(aside, hasLength(1), reason: 'the changed file is kept aside');
      expect((await c.upload(inv)).ok, isTrue);
    });

    test('a missing timesheet is made again from the record, byte for byte', () async {
      final inv = await c.issue(await c.generate('client1', nov));
      File(inv.timesheetPath).deleteSync();
      expect((await c.checkFiles(inv)).timesheet, FileCheck.missing);
      final done = await c.restoreFiles(inv);
      expect(done.single, contains('restored exactly'));
      expect(await sha256OfFile(inv.timesheetPath), inv.timesheetSha256);
    });

    test('a snapshot read back from the data file gives the same files', () async {
      final inv = await c.issue(await c.generate('client1', nov));
      final reloaded = (await store.load()).invoices.single;
      final again = controller(store);
      await again.load();
      File(inv.invoicePath).deleteSync();
      File(inv.timesheetPath).deleteSync();
      expect(await again.restoreFiles(reloaded), everyElement(contains('restored exactly')));
    });
  });

  group('moving a version 1 data file', () {
    test('uploaded invoices become issued, the rest drafts; the old file is kept', () async {
      final folder = Directory(p.join(dir.path, 'old'))..createSync();
      final pdf = File(p.join(folder.path, 'INV-000040.pdf'))..writeAsStringSync('%PDF old');
      final xlsx = File(p.join(folder.path, 'Timesheet_November_2026.xlsx'))
        ..writeAsStringSync('xlsx old');
      Map<String, Object?> rec(String number, int month, {String? uploaded}) => {
            'number': number,
            'clientId': 'client1',
            'year': 2026,
            'month': month,
            'issueDate': '2026-12-03',
            'dueDate': '2026-12-18',
            'currency': 'INR',
            'total': 5040,
            'timesheetPath': xlsx.path,
            'invoicePath': pdf.path,
            'uploadedAt': uploaded,
            'uploadedTo': uploaded == null ? '' : '/my-files/Invoices',
          };
      final v1 = {
        'formatVersion': 1,
        'settings': (Settings(business: sampleBusiness(), nextInvoiceNumber: 42)).toJson()
          ..remove('creditNotePrefix')
          ..remove('nextCreditNoteNumber'),
        'clients': [sampleClient().toJson()],
        'entries': [for (final e in sampleEntries('client1')) e.toJson()],
        'invoices': [
          rec('INV-000040', 11, uploaded: '2026-12-04T06:00:00.000Z'),
          rec('INV-000041', 10),
        ],
      };
      final old = MemoryStore.raw(jsonEncode(v1));
      final m = controller(old);
      await m.load();
      final a = m.invoiceByNumber('INV-000040')!;
      final b = m.invoiceByNumber('INV-000041')!;
      expect(a.isIssued && a.migrated, isTrue);
      expect(a.pdfSha256, sha256Hex(utf8.encode('%PDF old')));
      expect(a.timesheetSha256, sha256Hex(utf8.encode('xlsx old')));
      expect(m.snapshotOf(a)!.totals.total, 5040);
      expect(b.isDraft, isTrue);
      expect(m.settings.nextCreditNoteNumber, 1);
      expect(old.copies.keys, ['.v1']);
      expect(jsonDecode(old.copies['.v1']!)['formatVersion'], 1);
      expect(m.startupNotice, contains('1 uploaded invoice(s) are issued'));
      expect((await old.load()).loadedFormatVersion, AppData.formatVersion);
      expect(old.saves, 1);
    });

    test('a current file is not moved again', () async {
      final again = controller(store);
      await again.load();
      expect(store.copies, isEmpty);
      expect(again.startupNotice, isNull);
    });
  });
}
