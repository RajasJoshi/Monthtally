import 'dart:io';
import 'dart:typed_data';

import 'package:monthtally/src/export/invoice_pdf.dart';
import 'package:monthtally/src/models.dart';

/// Reads the bundled fonts straight from disk (no asset bundle in plain tests).
Future<InvoiceFonts> testFonts() async {
  Future<ByteData> load(String name) async =>
      ByteData.sublistView(await File('assets/fonts/$name').readAsBytes());
  return InvoiceFonts(
    regular: await load('Ubuntu-Regular.ttf'),
    bold: await load('Ubuntu-Bold.ttf'),
    light: await load('Ubuntu-Light.ttf'),
  );
}

Client sampleClient({double rate = 480, double tax = 0, String currency = 'INR'}) =>
    Client(
      id: 'client1',
      name: 'Example Energy Pvt. Ltd.',
      address: 'Unit 1, Example Business Park\nMumbai 400001\nMaharashtra, India',
      currency: currency,
      hourlyRate: rate,
      taxLabel: 'GST',
      taxRatePercent: tax,
      itemName: 'Software Development',
      projects: ['Alpha', 'Beta'],
    );

BusinessDetails sampleBusiness() => BusinessDetails(
      name: 'Sample Consultant',
      address: '1 Example Lane,\nMumbai 400002\nMaharashtra, India',
    );

/// Out of order on purpose; the two entries on 2 Nov must keep this order.
List<TimeEntry> sampleEntries(String clientId) => [
      TimeEntry(clientId: clientId, date: DateTime(2026, 11, 3), hours: 7.5,
          project: 'Alpha', activity: 'Development', description: 'Kernel update'),
      TimeEntry(clientId: clientId, date: DateTime(2026, 11, 2), hours: 0.5,
          project: 'Beta', activity: 'Support', description: 'Board debugging'),
      TimeEntry(clientId: clientId, date: DateTime(2026, 11, 2), hours: 2,
          project: 'Beta', activity: 'Development', description: 'Yocto build'),
      TimeEntry(clientId: clientId, date: DateTime(2026, 11, 4), hours: 0.5,
          project: 'Alpha', activity: 'Meeting', description: 'Client meeting'),
    ];
