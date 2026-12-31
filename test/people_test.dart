import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/app_controller.dart';
import 'package:monthtally/src/billing.dart';
import 'package:monthtally/src/export/timesheet_xlsx.dart';
import 'package:monthtally/src/locking.dart';
import 'package:monthtally/src/models.dart';
import 'package:monthtally/src/store.dart';
import 'package:path/path.dart' as p;

import 'app_controller_test.dart' show FakeUploader;
import 'helpers.dart';

String cellText(Sheet sheet, String at) {
  final v = sheet.cell(CellIndex.indexByString(at)).value;
  return v is TextCellValue ? v.value.text ?? '' : '$v';
}

void main() {
  const nov = Period(2026, 11);

  group('data', () {
    test('a person, an entry\'s person and per-person rates survive JSON', () {
      final x = Person(id: 'p1', name: 'Asha');
      final s = Settings(people: [x]);
      final back = Settings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, Object?>);
      expect(back.people.single.name, 'Asha');
      expect(back.nameOf('p1'), 'Asha');

      final c = sampleClient()..personRates['p1'] = 600;
      final c2 = Client.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>);
      expect(c2.rateFor('p1'), 600);
      expect(c2.rateFor('someone-else'), 480);
      expect(c2.rateFor(''), 480);

      final e = TimeEntry(clientId: 'client1', date: DateTime(2026, 11, 2), hours: 2, personId: 'p1');
      expect(TimeEntry.fromJson(e.toJson()).personId, 'p1');
    });

    test('entries and clients saved before people existed are yours, at the client rate', () {
      final e = TimeEntry.fromJson({'id': 'e1', 'clientId': 'client1', 'date': '2026-11-02', 'hours': 2});
      expect(e.personId, '');
      final json = sampleClient().toJson();
      expect(json.containsKey('personRates'), isFalse, reason: 'unchanged for clients with none');
      expect(Client.fromJson(json).personRates, isEmpty);
    });

    test('your name is used for your entries and for an unknown person', () {
      final s = Settings(business: sampleBusiness(), timesheetUserName: 'Sam');
      expect(s.nameOf(''), 'Sam');
      expect(s.nameOf('gone'), 'Sam');
    });
  });

  group('invoice totals', () {
    final client = sampleClient()..personRates['p1'] = 600;
    TimeEntry e(double h, [String who = '']) =>
        TimeEntry(clientId: 'client1', date: DateTime(2026, 11, 2), hours: h, personId: who);

    test('one line: each person\'s hours at their rate, summed', () {
      final t = InvoiceTotals.compute(client, [e(10), e(5.5, 'p1')]);
      expect(t.totalHours, 15.5);
      expect(t.subtotal, 10 * 480 + 5.5 * 600);
      expect(t.total, 8100);
      expect(t.mixedRates, isTrue);
      expect(t.rate, 522.58, reason: 'the average, amount / hours');
      expect([for (final x in t.byPerson) (x.personId, x.hours, x.rate)],
          [('', 10.0, 480.0), ('p1', 5.5, 600.0)]);
    });

    test('everyone at the same rate reads hours x rate, as before', () {
      final same = sampleClient()..personRates['p1'] = 480;
      final t = InvoiceTotals.compute(same, [e(10), e(0.5, 'p1')]);
      expect(t.mixedRates, isFalse);
      expect(t.rate, 480);
      expect(t.total, 5040);
    });

    test('someone with no rate for the client is billed at the client rate', () {
      final t = InvoiceTotals.compute(client, [e(2, 'p2')]);
      expect(t.rate, 480);
      expect(t.total, 960);
    });

    test('tax applies to the whole line', () {
      final taxed = sampleClient(tax: 18)..personRates['p1'] = 600;
      final t = InvoiceTotals.compute(taxed, [e(1), e(1, 'p1')]);
      expect(t.subtotal, 1080);
      expect(t.taxAmount, 194.4);
      expect(t.total, 1274.4);
    });
  });

  test('the timesheet shows who did each row', () {
    final entries = [
      TimeEntry(clientId: 'c', date: DateTime(2026, 11, 2), hours: 2, project: 'Alpha'),
      TimeEntry(clientId: 'c', date: DateTime(2026, 11, 3), hours: 1, project: 'Alpha', personId: 'p1'),
    ];
    final sheet = Excel.decodeBytes(
        buildTimesheetXlsx(userName: 'Sam', entries: entries, people: {'p1': 'Asha'}))[timesheetSheetName];
    expect(cellText(sheet, 'C2'), 'Sam');
    expect(cellText(sheet, 'C3'), 'Asha');
    expect(num.parse(cellText(sheet, 'F6')), 3);
  });

  group('controller', () {
    late Directory dir;
    late MemoryStore store;
    late AppController c;

    AppController controller(DataStore s) => AppController(
          store: s,
          defaultOutputDir: p.join(dir.path, 'Invoices'),
          fontLoader: testFonts,
          uploaderFactory: (_) => FakeUploader(),
          clock: () => DateTime(2026, 12, 3, 10),
        );

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('mt_people');
      store = MemoryStore();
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

    test('add a person with a rate, log their hours, and issue one invoice', () async {
      final asha = Person(name: ' Asha ');
      await c.savePerson(asha, rates: {'client1': 600});
      expect(c.people.single.name, 'Asha');
      await c.saveEntry(TimeEntry(
          clientId: 'client1', date: DateTime(2026, 11, 5), hours: 4,
          project: 'Alpha', activity: 'Development', description: 'Tests', personId: asha.id));

      final draft = await c.generate('client1', nov);
      expect(draft.total, 10.5 * 480 + 4 * 600);
      final issued = await c.issue(draft);
      final sheet = Excel.decodeBytes(File(issued.timesheetPath).readAsBytesSync())['Sheet1'];
      expect(cellText(sheet, 'C2'), 'Sam');
      expect(cellText(sheet, 'C6'), 'Asha');
      expect(num.parse(cellText(sheet, 'F9')), 14.5);

      // Renaming Asha or changing her rate later leaves the issued invoice as it was.
      await c.savePerson(Person(id: asha.id, name: 'Asha K'), rates: {'client1': 700});
      final snap = c.snapshotOf(issued)!;
      expect(snap.people, {asha.id: 'Asha'});
      expect(snap.totals.total, 7440);
      final check = await c.checkFiles(issued);
      expect([check.pdf, check.timesheet], [FileCheck.ok, FileCheck.ok]);
      await File(issued.timesheetPath).delete();
      await c.restoreFiles(issued);
      expect(await sha256OfFile(issued.timesheetPath), issued.timesheetSha256);
    });

    test('names must be unique, and can\'t be yours', () async {
      await c.savePerson(Person(name: 'Asha'));
      expect(() => c.savePerson(Person(name: 'asha')), throwsArgumentError);
      expect(() => c.savePerson(Person(name: 'Sam')), throwsArgumentError);
      expect(() => c.savePerson(Person(name: '  ')), throwsArgumentError);
    });

    test('a person with hours is archived; one without is deleted with their rates', () async {
      final a = Person(name: 'Asha');
      final b = Person(name: 'Ben');
      await c.savePerson(a, rates: {'client1': 600});
      await c.savePerson(b, rates: {'client1': 500});
      await c.saveEntry(TimeEntry(clientId: 'client1', date: DateTime(2026, 11, 6), hours: 1, personId: a.id));

      expect(await c.removePerson(a.id), isFalse);
      expect(c.people.map((x) => x.name), ['Ben']);
      expect(c.archivedPeople.single.name, 'Asha');
      expect(c.clientById('client1')!.personRates[a.id], 600, reason: 'kept for their hours');

      expect(await c.removePerson(b.id), isTrue);
      expect(c.settings.people.map((x) => x.name), ['Asha']);
      expect(c.clientById('client1')!.personRates.containsKey(b.id), isFalse);

      await c.restorePerson(a.id);
      expect(c.people.single.name, 'Asha');
    });

    test('clearing a rate puts the person back on the client rate', () async {
      final a = Person(name: 'Asha');
      await c.savePerson(a, rates: {'client1': 600});
      await c.savePerson(a, rates: {'client1': null});
      expect(c.clientById('client1')!.rateFor(a.id), 480);
    });

    test('settings saved from the Settings page keep the people', () async {
      await c.savePerson(Person(name: 'Asha'));
      final s = Settings.fromJson(c.settings.toJson());
      await c.saveSettings(s);
      expect(c.settings.people.single.name, 'Asha');
    });

    test('fill weekdays works per person', () async {
      final a = Person(name: 'Asha');
      await c.savePerson(a);
      final mine = await c.fillWeekdays('client1', nov, 8, 'Work');
      final hers = await c.fillWeekdays('client1', nov, 4, 'Work', personId: a.id);
      expect(hers, mine + 3, reason: 'the three days with your sample hours are free for her');
      expect(c.entriesFor('client1', nov).where((e) => e.personId == a.id), hasLength(hers));
    });

    test('a format 2 file moves to the current format with nothing changed and a .v2 copy kept', () async {
      final v2 = c.data.toJson()..['formatVersion'] = 2;
      final old = MemoryStore.raw(jsonEncode(v2));
      final m = controller(old);
      await m.load();
      expect(old.copies.keys, ['.v2']);
      expect(m.startupNotice, isNull);
      expect(m.data.entries.every((e) => e.personId.isEmpty), isTrue);
      expect((await old.load()).loadedFormatVersion, AppData.formatVersion);
      expect(InvoiceTotals.compute(m.clientById('client1')!, m.entriesFor('client1', nov)).total, 5040);
    });
  });

  test('an invoice snapshot from before people still reads, and its totals stay', () {
    final snap = InvoiceSnapshot.capture(
      number: 'INV-000040',
      settings: Settings(business: sampleBusiness(), timesheetUserName: 'Sam'),
      client: sampleClient(),
      entries: sampleEntries('client1'),
      period: nov,
      issueDate: DateTime(2026, 11, 30),
      dueDate: DateTime(2026, 12, 15),
      issuedAt: DateTime.utc(2026, 12, 1),
    );
    final json = snap.toJson();
    expect(json.containsKey('people'), isFalse);
    final back = InvoiceSnapshot.fromJson(jsonDecode(jsonEncode(json)) as Map<String, Object?>);
    expect(back.people, isEmpty);
    expect(back.totals.total, 5040);
  });
}
