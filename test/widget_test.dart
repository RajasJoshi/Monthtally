import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/app_controller.dart';
import 'package:monthtally/src/backups.dart';
import 'package:monthtally/src/billing.dart';
import 'package:monthtally/src/locking.dart';
import 'package:monthtally/src/models.dart';
import 'package:monthtally/src/store.dart';
import 'package:monthtally/src/ui/home.dart';
import 'package:monthtally/src/ui/import_dialog.dart';
import 'package:monthtally/src/upload/uploader.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';
import 'import_test.dart' show oldTimesheet, zohoStylePdf;

class ToolOnlyUploader implements DriveUploader {
  ToolOnlyUploader(this.tool);
  final DriveStatus tool;
  @override
  String get serviceName => 'Proton Drive';
  @override
  Future<DriveStatus> checkTool() async => tool;
  @override
  Future<DriveStatus> checkStatus(String f) async => const DriveStatus(DriveState.ready);
  @override
  Future<void> ensureFolder(String f) async {}
  @override
  Future<void> signIn({void Function(Uri url)? onSignInUrl}) async {}
  @override
  Future<UploadResult> upload(List<String> f, String r) async =>
      const UploadResult(uploaded: 2, skipped: 0, failures: []);
}

/// Opens the dropdown labelled [label] and picks [item].
Future<void> pick(WidgetTester tester, String label, String item) async {
  final field = find.ancestor(
      of: find.text(label), matching: find.byWidgetPredicate((w) => w is DropdownButtonFormField));
  await tester.ensureVisible(field.first);
  await tester.tap(field.first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

void main() {
  Future<AppController> pump(WidgetTester tester, AppData data,
      {DateTime? now, DriveStatus tool = const DriveStatus(DriveState.ready)}) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = AppController(
      store: MemoryStore(data),
      defaultOutputDir: '/tmp/invoices-test',
      fontLoader: testFonts,
      clock: () => now ?? DateTime(2026, 11, 20),
      uploaderFactory: (_) => ToolOnlyUploader(tool),
    );
    await tester.pumpWidget(MonthtallyApp(controller: c));
    await c.load();
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets('with no clients the timesheet asks for one', (tester) async {
    await pump(tester, AppData());
    expect(find.text('Add a client first: who you bill, the hourly rate and currency.'), findsOneWidget);
    await tester.tap(find.text('Add a client'));
    await tester.pumpAndSettle();
    expect(find.text('No clients yet. Add one to start a timesheet.'), findsOneWidget);
  });

  testWidgets('add a client through the form', (tester) async {
    final c = await pump(tester, AppData());
    await tester.tap(find.text('Clients').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add client'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name (Bill To)'), 'Globex');
    await tester.enterText(find.widgetWithText(TextFormField, 'Hourly rate'), '75');
    await pick(tester, 'Currency', 'GBP');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(c.clients.single.name, 'Globex');
    expect(c.clients.single.currency, 'GBP');
    expect(find.text('Software Development, £75.00 per hour, no tax'), findsOneWidget);
  });

  testWidgets('timesheet shows the month total', (tester) async {
    final client = sampleClient();
    await pump(tester, AppData(clients: [client], entries: sampleEntries(client.id)));
    expect(find.text('November 2026'), findsOneWidget);
    expect(find.text('Yocto build'), findsOneWidget);
    expect(find.text('Beta · Development'), findsOneWidget);
    expect(find.text('10.5 hours × ₹480.00 = ₹5,040.00'), findsOneWidget);
    expect(find.text('Make draft invoice'), findsOneWidget);
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('December 2026'), findsOneWidget);
  });

  testWidgets('adding hours offers your projects and activities', (tester) async {
    final client = sampleClient();
    final c = await pump(tester, AppData(clients: [client]));
    await tester.tap(find.text('Add hours'));
    await tester.pumpAndSettle();
    await pick(tester, 'Project', 'Alpha');
    await pick(tester, 'Activity', 'Support');
    await tester.enterText(find.widgetWithText(TextFormField, 'Comment'), 'Helped the team');
    await tester.enterText(find.widgetWithText(TextFormField, 'Hours'), '0,5');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final e = c.data.entries.single;
    expect([e.project, e.activity, e.description, e.hours], ['Alpha', 'Support', 'Helped the team', 0.5]);
    expect(e.date, DateTime(2026, 11, 20));
  });

  testWidgets('early in a month you log last month, from its first working day', (tester) async {
    final c = await pump(tester, AppData(clients: [sampleClient()]), now: DateTime(2026, 12, 3));
    expect(find.text('November 2026'), findsOneWidget);
    await tester.tap(find.text('Add hours'));
    await tester.pumpAndSettle();
    expect(find.text('Monday 2 November 2026'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(c.data.entries.single.date, DateTime(2026, 11, 2));
  });

  testWidgets('client form: add, rename and remove projects', (tester) async {
    final client = sampleClient();
    final c = await pump(tester, AppData(clients: [client], entries: sampleEntries(client.id)));
    await tester.tap(find.text('Clients').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Example Energy Pvt. Ltd.'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'New project'), 'Gamma');
    await tester.ensureVisible(find.text('Add project'));
    await tester.tap(find.text('Add project'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'New project'), 'alpha');
    await tester.ensureVisible(find.text('Add project'));
    await tester.tap(find.text('Add project'));
    await tester.pumpAndSettle();
    expect(find.text('alpha is already in the list'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'New project'), '');

    await tester.ensureVisible(find.byTooltip('Rename Alpha'));
    await tester.tap(find.byTooltip('Rename Alpha'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'New name'), 'Alpha Labs');
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect(find.text('was Alpha'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Remove Beta'));
    await tester.tap(find.byTooltip('Remove Beta'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(c.clients.single.projects, ['Alpha Labs', 'Gamma']);
    final projects = c.data.entries.map((e) => e.project).toSet();
    expect(projects, {'Alpha Labs', 'Beta'}, reason: 'Beta hours stay as logged');
  });

  testWidgets('fill weekdays dialog fills the month', (tester) async {
    final client = sampleClient();
    final c = await pump(tester, AppData(clients: [client]));
    await tester.tap(find.text('Fill weekdays'));
    await tester.pumpAndSettle();
    await pick(tester, 'Project', 'Alpha');
    await tester.enterText(find.widgetWithText(TextFormField, 'Hours per day'), '2');
    await tester.tap(find.text('Fill'));
    await tester.pumpAndSettle();
    expect(c.data.entries, hasLength(21));
    expect(c.data.entries.every((e) => e.project == 'Alpha' && e.hours == 2), isTrue);
  });

  testWidgets('start-up says when proton-drive is missing', (tester) async {
    await pump(tester, AppData(),
        tool: const DriveStatus(DriveState.toolMissing, 'Could not start "proton-drive".'));
    expect(find.textContaining('Uploading to Proton Drive won\'t work yet'), findsOneWidget);
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.textContaining('won\'t work yet'), findsNothing);
  });

  testWidgets('no banner when proton-drive is fine', (tester) async {
    await pump(tester, AppData());
    expect(find.textContaining('won\'t work yet'), findsNothing);
  });

  testWidgets('a client with hours is archived and can be restored', (tester) async {
    final client = sampleClient();
    final c = await pump(tester, AppData(clients: [client], entries: sampleEntries(client.id)));
    await tester.tap(find.text('Clients').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Archive client'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(find.text('No clients yet. Add one to start a timesheet.'), findsOneWidget);
    expect(c.data.entries, hasLength(4));
    await tester.tap(find.text('Show archived (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(c.clients, hasLength(1));
  });

  testWidgets('settings page shows the next invoice number', (tester) async {
    await pump(tester, AppData(settings: Settings(nextInvoiceNumber: 40)));
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Next invoice: INV-000040 (after you save)'), findsOneWidget);
    expect(find.text('Next credit note: CN-000001'), findsOneWidget);
  });

  testWidgets('a draft can be issued; an issued month is locked', (tester) async {
    final client = sampleClient();
    final c = await pump(tester,
        AppData(clients: [client], entries: sampleEntries(client.id))
          ..settings.nextInvoiceNumber = 40,
        now: DateTime(2026, 11, 30));
    final draft = InvoiceRecord(
        number: 'INV-000040', clientId: client.id, year: 2026, month: 11,
        issueDate: DateTime(2026, 11, 30), dueDate: DateTime(2026, 12, 15),
        currency: 'INR', total: 5040, timesheetPath: '/nowhere/t.xlsx',
        invoicePath: '/nowhere/INV-000040.pdf');
    c.data.invoices.add(draft);
    c.data.settings.nextInvoiceNumber = 41;
    await c.saveSettings(c.settings);
    await tester.pumpAndSettle();
    expect(find.text('Issue INV-000040'), findsOneWidget);
    expect(find.text('Make draft again'), findsOneWidget);
    expect(find.textContaining('not issued yet'), findsOneWidget);

    // Locked: as if issued.
    draft
      ..status = InvoiceStatus.issued
      ..snapshot = InvoiceSnapshot.capture(
              number: 'INV-000040', settings: c.settings, client: client,
              entries: c.entriesFor(client.id, const Period(2026, 11)),
              period: const Period(2026, 11), issueDate: draft.issueDate,
              dueDate: draft.dueDate, issuedAt: DateTime(2026, 11, 30, 12))
          .toJson();
    await c.saveSettings(c.settings);
    await tester.pumpAndSettle();
    expect(find.text('Issue INV-000040'), findsNothing);
    expect(find.text('Make draft again'), findsNothing);
    expect(find.text('Upload to Proton Drive'), findsOneWidget);
    expect(find.textContaining('locked'), findsOneWidget);

    // Deleting hours in that month warns first.
    await tester.tap(find.byTooltip('Delete').first);
    await tester.pumpAndSettle();
    expect(find.text('November 2026 is already invoiced'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(c.data.entries, hasLength(4));
  });

  testWidgets('add a person with a rate in Settings', (tester) async {
    final client = sampleClient();
    final c = await pump(tester, AppData(
        settings: Settings(business: sampleBusiness(), timesheetUserName: 'Sam'), clients: [client]));
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    final addPerson = find.text('Add person');
    await tester.scrollUntilVisible(addPerson, 200,
        scrollable: find.ancestor(of: addPerson, matching: find.byType(Scrollable)).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add person'));
    await tester.pumpAndSettle();
    expect(find.text('Add person'), findsNWidgets(2), reason: 'button and dialog title');
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'sam');
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect(find.text('Already on the list'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Asha');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Hourly rate for ${client.name} (INR)'), '600');
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    final asha = c.people.single;
    expect(asha.name, 'Asha');
    expect(c.clientById(client.id)!.rateFor(asha.id), 600);
    expect(find.text('${client.name} ₹600.00 per hour'), findsOneWidget);
  });

  testWidgets('hours can be logged for someone else, and the total shows each rate',
      (tester) async {
    final client = sampleClient()..personRates['p1'] = 600;
    final c = await pump(tester, AppData(
      settings: Settings(timesheetUserName: 'Sam', people: [Person(id: 'p1', name: 'Asha')]),
      clients: [client],
      entries: sampleEntries(client.id),
    ));
    await tester.tap(find.text('Add hours'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam (you)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asha').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Hours'), '4');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(c.data.entries.where((e) => e.personId == 'p1').single.hours, 4);
    expect(find.text('14.5 hours = ₹7,440.00'), findsOneWidget);
    expect(find.text('Sam 10.5 h × ₹480.00, Asha 4 h × ₹600.00'), findsOneWidget);
  });

  testWidgets('Add new in a dropdown adds a project, kept for next time', (tester) async {
    final client = sampleClient();
    final c = await pump(tester, AppData(clients: [client]));
    await tester.tap(find.text('Add hours'));
    await tester.pumpAndSettle();
    await pick(tester, 'Project', 'Add new…');
    expect(find.text('New project'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Project'), 'Gamma');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Gamma'), findsOneWidget, reason: 'picked in the dropdown');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(c.data.entries.single.project, 'Gamma');
    expect(c.clientById(client.id)!.projects, contains('Gamma'));
  });

  testWidgets('a new currency code is checked and upper-cased', (tester) async {
    final c = await pump(tester, AppData());
    await tester.tap(find.text('Clients').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add client'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name (Bill To)'), 'Nordic AB');
    await tester.enterText(find.widgetWithText(TextFormField, 'Hourly rate'), '900');
    await pick(tester, 'Currency', 'Add new…');
    await tester.enterText(find.widgetWithText(TextFormField, 'Currency').last, 'sekk');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('3-letter code, e.g. INR'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Currency').last, 'sek');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(c.clients.single.currency, 'SEK');
  });

  testWidgets('analytics shows hours by type of task, from your own data', (tester) async {
    final client = sampleClient();
    final c = await pump(tester, AppData(clients: [client], entries: sampleEntries(client.id)));
    await tester.tap(find.text('Analytics').last);
    await tester.pumpAndSettle();
    expect(find.text('10.5'), findsWidgets);
    expect(find.text('By type of task (activity)'), findsOneWidget);
    expect(find.text('Development'), findsOneWidget);
    expect(find.text('9.5 h'), findsWidgets);
    await pick(tester, 'Period', 'Last month'); // October: the clock says 20 Nov
    expect(find.text('No hours in this period yet.'), findsOneWidget);
    expect(c.data.entries, hasLength(4), reason: 'analytics only reads');
  });

  testWidgets('Settings lists the backups, newest first', (tester) async {
    final dir = Directory.systemTemp.createTempSync('mt_bk_ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    final folder = Directory('${dir.path}/backups')..createSync();
    for (final t in ['2026-11-30_091544', '2026-12-02_201833']) {
      File('${folder.path}/monthtally_data_$t.json').writeAsStringSync('{}');
    }
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = AppController(
      store: MemoryStore(AppData()),
      backups: Backups(File('${dir.path}/monthtally_data.json')),
      defaultOutputDir: '/tmp/invoices-test',
      fontLoader: testFonts,
      clock: () => DateTime(2026, 11, 20),
      uploaderFactory: (_) => ToolOnlyUploader(const DriveStatus(DriveState.ready)),
    );
    await tester.pumpWidget(MonthtallyApp(controller: c));
    await tester.runAsync(() => c.load());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    final newest = find.text('Wed 2 Dec 2026, 20:18');
    await tester.scrollUntilVisible(newest, 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Mon 30 Nov 2026, 09:15'), findsOneWidget);
    expect(find.text('Restore'), findsNWidgets(2));
    expect(tester.getTopLeft(newest).dy,
        lessThan(tester.getTopLeft(find.text('Mon 30 Nov 2026, 09:15')).dy));
  });

  testWidgets('an invoice whose upload failed offers Retry upload', (tester) async {
    final client = sampleClient();
    final r = InvoiceRecord(
      number: 'INV-000040', clientId: client.id, year: 2026, month: 10,
      issueDate: DateTime(2026, 10, 31), dueDate: DateTime(2026, 11, 15),
      currency: 'INR', total: 5040, timesheetPath: '', invoicePath: '',
      status: InvoiceStatus.issued,
    );
    final c = await pump(tester, AppData(clients: [client], invoices: [r]));
    c.uploadErrors['INV-000040'] = 'Network is unreachable';
    await tester.tap(find.text('Invoices').last);
    await tester.pumpAndSettle();
    expect(find.text('Upload failed'), findsOneWidget);
    expect(find.text('Upload failed: Network is unreachable'), findsOneWidget);
    expect(find.byTooltip('Retry upload'), findsOneWidget);
  });

  testWidgets('the import preview shows each file and saves what is ticked', (tester) async {
    final dir = Directory.systemTemp.createTempSync('mt_import_ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    final globex = Client(id: 'g', name: 'Globex Systems', hourlyRate: 480, projects: ['Portal']);
    final c = await pump(tester, AppData(
        clients: [globex],
        settings: Settings(business: sampleBusiness(), nextInvoiceNumber: 12, outputDir: dir.path)));
    await tester.tap(find.text('Invoices').last);
    await tester.pumpAndSettle();
    expect(find.text('Import old files'), findsOneWidget);

    final sheetPath = p.join(dir.path, 'Timesheet_September_2025.xlsx');
    final pdfPath = p.join(dir.path, 'INV-000012.pdf');
    File(sheetPath).writeAsBytesSync(oldTimesheet());
    File(pdfPath).writeAsBytesSync(zohoStylePdf());
    final sheet = (await tester.runAsync(() => c.readTimesheetForImport(sheetPath)))!;
    final bill = (await tester.runAsync(() => c.readInvoiceForImport(pdfPath)))!;

    final context = tester.element(find.text('Invoices').first);
    showDialog<void>(
        context: context,
        builder: (_) => ImportPreviewDialog(controller: c, timesheets: [sheet], invoices: [bill]));
    await tester.pumpAndSettle();
    expect(find.text('Timesheet_September_2025.xlsx'), findsOneWidget);
    expect(find.text('Sheet1: 3 rows, 10 hours, September 2025'), findsOneWidget);
    expect(find.text('User "Dana Lee" is'), findsOneWidget);
    expect(find.text('New person: Dana Lee'), findsOneWidget);
    expect(find.text('INV-000012.pdf'), findsOneWidget);
    expect(find.text('Bill to Globex Systems, 25 hours'), findsOneWidget);
    expect(find.textContaining('your next new invoice is INV-000013'), findsOneWidget);

    // Fix the total read from the PDF, then import.
    await tester.enterText(find.widgetWithText(TextField, 'Total'), '12,500.00');
    await tester.pump();
    await tester.tap(find.text('Import 2 files'));
    for (var k = 0; k < 50 && find.byType(ImportPreviewDialog).evaluate().isNotEmpty; k++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byType(ImportPreviewDialog), findsNothing);
    expect(c.data.entries, hasLength(3));
    expect(c.invoiceByNumber('INV-000012')!.total, 12500);
    expect(find.text('Imported'), findsOneWidget);
    expect(find.textContaining('Imported from INV-000012.pdf'), findsOneWidget);
    expect(find.byTooltip('Open Excel timesheet'), findsNothing);
  });
}
