import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/app_controller.dart';
import 'package:monthtally/src/billing.dart';
import 'package:monthtally/src/store.dart';
import 'package:monthtally/src/upload/uploader.dart';
import 'package:path/path.dart' as p;

import 'app_controller_test.dart' show FakeUploader;
import 'helpers.dart';

/// Fails the first [failures] uploads in the given way, then succeeds.
class FlakyUploader extends FakeUploader {
  FlakyUploader(this.failures);
  final List<Object> failures;
  var calls = 0;

  @override
  Future<UploadResult> upload(List<String> localFiles, String remoteFolder) async {
    uploads.add((localFiles, remoteFolder));
    if (calls < failures.length) {
      final f = failures[calls++];
      if (f is UploadException) throw f;
      return f as UploadResult;
    }
    calls++;
    return UploadResult(uploaded: localFiles.length, skipped: 0, failures: const []);
  }
}

void main() {
  const nov = Period(2026, 11);
  late Directory dir;
  late List<Duration> waited;
  late List<String> said;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mt_retry');
    waited = [];
    said = [];
  });
  tearDown(() async => dir.delete(recursive: true));

  Future<(AppController, dynamic)> setUpWith(FlakyUploader up) async {
    final c = AppController(
      store: MemoryStore(),
      defaultOutputDir: p.join(dir.path, 'Invoices'),
      fontLoader: testFonts,
      uploaderFactory: (_) => up,
      clock: () => DateTime(2026, 12, 3, 10),
    )..wait = (d) async => waited.add(d);
    await c.load();
    c.data.settings
      ..business = sampleBusiness()
      ..nextInvoiceNumber = 40;
    await c.saveClient(sampleClient());
    for (final e in sampleEntries('client1')) {
      await c.saveEntry(e);
    }
    final r = await c.issue(await c.generate('client1', nov));
    return (c, r);
  }

  test('a temporary error is tried again after a growing wait, then it uploads', () async {
    final up = FlakyUploader([
      UploadException('connection reset by peer'),
      UploadException('proton-drive did not finish in time.'),
    ]);
    final (c, r) = await setUpWith(up);
    final result = await c.upload(r, onStatus: said.add);
    expect(result.ok, isTrue);
    expect(up.uploads, hasLength(3));
    expect(waited, [const Duration(seconds: 3), const Duration(seconds: 10)]);
    expect(said.first, contains('try 2 of 4'));
    expect(r.uploadedAt, isNotNull);
    expect(c.uploadErrors, isEmpty);
  });

  test('after a partial failure only the file that failed is sent again', () async {
    final up = FlakyUploader([
      const UploadResult(
          uploaded: 1, skipped: 0, failures: [UploadFailure('INV-000040.pdf', 'HTTP 503')]),
    ]);
    final (c, r) = await setUpWith(up);
    final result = await c.upload(r);
    expect(result.ok, isTrue);
    expect(result.uploaded, 2);
    expect(up.uploads.last.$1, [r.invoicePath]);
  });

  test('it gives up after three retries and remembers why, for Retry upload', () async {
    final up = FlakyUploader(List.filled(4, UploadException('Network is unreachable')));
    final (c, r) = await setUpWith(up);
    await expectLater(c.upload(r), throwsA(isA<UploadException>()));
    expect(up.uploads, hasLength(4));
    expect(waited, hasLength(3));
    expect(c.uploadErrors[r.number], 'Network is unreachable');
    expect(r.uploadedAt, isNull);

    // Retry upload sends the same files; nothing is made again.
    final pdf = File(r.invoicePath).readAsBytesSync();
    final again = await c.upload(r);
    expect(again.ok, isTrue);
    expect(up.uploads.last.$1, [r.timesheetPath, r.invoicePath]);
    expect(File(r.invoicePath).readAsBytesSync(), pdf);
    expect(c.uploadErrors, isEmpty);
  });

  test('sign-in, tool and setting problems are not retried', () async {
    for (final e in [
      UploadException('Not signed in to Proton Drive.', state: DriveState.signedOut),
      UploadException('The Proton Drive folder must start with /my-files.', permanent: true),
      UploadException('Storage quota exceeded'),
    ]) {
      final up = FlakyUploader([e]);
      final (c, r) = await setUpWith(up);
      await expectLater(c.upload(r), throwsA(isA<UploadException>()));
      expect(up.uploads, hasLength(1), reason: e.message);
      expect(waited, isEmpty);
    }
  });

  test('a failed file Proton refuses for good is not sent again', () async {
    final up = FlakyUploader([
      const UploadResult(
          uploaded: 1, skipped: 0, failures: [UploadFailure('INV-000040.pdf', 'Quota exceeded')]),
    ]);
    final (c, r) = await setUpWith(up);
    final result = await c.upload(r);
    expect(result.ok, isFalse);
    expect(up.uploads, hasLength(1));
    expect(c.uploadErrors[r.number], contains('Quota exceeded'));
  });
}
