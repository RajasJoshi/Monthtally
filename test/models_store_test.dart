import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/models.dart';
import 'package:monthtally/src/store.dart';

import 'helpers.dart';

void main() {
  AppData sample() {
    final c = sampleClient();
    return AppData(
      settings: Settings(
        business: sampleBusiness(),
        nextInvoiceNumber: 40,
        timesheetUserName: 'Sam',
        activities: ['Development', 'Support'],
        signatureImagePath: '/home/me/sig.png',
        protonFolder: '/my-files/Work/Invoices',
        protonFileConflictStrategy: 'skip',
      ),
      clients: [c],
      entries: sampleEntries(c.id),
      invoices: [
        InvoiceRecord(
          number: 'INV-000039',
          clientId: c.id,
          year: 2026,
          month: 11,
          issueDate: DateTime(2026, 12, 3),
          dueDate: DateTime(2026, 12, 18),
          currency: 'INR',
          total: 50400,
          timesheetPath: '/x/a.xlsx',
          invoicePath: '/x/b.pdf',
          uploadedAt: DateTime.utc(2026, 12, 3, 10),
          uploadedTo: '/my-files/Work/Invoices/x/2026-11',
        ),
      ],
    );
  }

  test('AppData survives a JSON round trip', () {
    final a = sample();
    final b = AppData.fromJson(jsonDecode(jsonEncode(a.toJson())) as Map<String, Object?>);
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
    expect(b.settings.nextInvoiceNumber, 40);
    expect(b.settings.userNameForTimesheet, 'Sam');
    expect(b.clients.single.projects, ['Alpha', 'Beta']);
    expect(b.entries.first.project, 'Alpha');
    expect(b.entries.first.activity, 'Development');
    expect(b.invoices.single.uploadedAt!.toUtc(), DateTime.utc(2026, 12, 3, 10));
  });

  test('defaults match your earlier invoices', () {
    final s = Settings();
    expect(s.invoiceTitle, 'TAX INVOICE');
    expect(s.invoicePrefix, 'INV-');
    expect(s.invoiceNumberDigits, 6);
    expect(s.paymentTermsDays, 15);
    expect(s.activities, ['Development', 'Support', 'Meeting']);
    expect(Client(name: 'x').itemName, 'Software Development');
  });

  test('timesheet user falls back to your name', () {
    final s = Settings(business: BusinessDetails(name: 'Sample Consultant'));
    expect(s.userNameForTimesheet, 'Sample Consultant');
  });

  test('missing fields get defaults; unknown strategy falls back', () {
    final s = Settings.fromJson({'protonFileConflictStrategy': 'delete-everything'});
    expect(s.protonFileConflictStrategy, 'create-new-revision');
    expect(s.protonFolder, '/my-files/Invoices');
    expect(s.nextInvoiceNumber, 1);
    expect(AppData.fromJson({}).clients, isEmpty);
  });

  test('refuses a file from a newer version', () {
    expect(() => AppData.fromJson({'formatVersion': 99}), throwsFormatException);
  });

  group('JsonFileStore', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('invoice_store'));
    tearDown(() async => dir.delete(recursive: true));

    test('empty when no file yet, then saves and loads', () async {
      final store = JsonFileStore(File('${dir.path}/sub/data.json'));
      expect((await store.load()).clients, isEmpty);
      await store.save(sample());
      final back = await store.load();
      expect(back.clients.single.name, 'Example Energy Pvt. Ltd.');
      expect(File('${dir.path}/sub/data.json.tmp').existsSync(), isFalse);
    });

    test('keeps the previous version as .bak', () async {
      final store = JsonFileStore(File('${dir.path}/data.json'));
      await store.save(sample());
      await store.save(sample()..clients.first.name = 'Renamed');
      final bak = jsonDecode(await File('${dir.path}/data.json.bak').readAsString()) as Map;
      expect((bak['clients'] as List).first['name'], 'Example Energy Pvt. Ltd.');
      expect((await store.load()).clients.first.name, 'Renamed');
    });

    test('a damaged file is reported, not replaced', () async {
      final f = File('${dir.path}/data.json')..writeAsStringSync('{not json');
      await expectLater(JsonFileStore(f).load(), throwsFormatException);
      expect(f.readAsStringSync(), '{not json');
    });
  });
}
