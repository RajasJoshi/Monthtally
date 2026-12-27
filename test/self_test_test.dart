import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/self_test.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';

void main() {
  late Directory out;
  setUp(() async => out = await Directory.systemTemp.createTemp('mt_selftest'));
  tearDown(() async => out.delete(recursive: true));

  test('the build self-test passes and keeps everything inside its folder', () async {
    final c = selfTestController(out, fontLoader: testFonts);
    final checks = await runSelfChecks(c, out);
    expect(checks, contains('invoice number INV-000040'));
    expect(checks, contains('timesheet has the six columns'));
    expect(checks, contains('timesheet shows each person'));
    expect(c.store.location, startsWith(out.path));
    final folder = p.join(out.path, 'Invoices', 'Example-Client-Ltd', '2026-11');
    expect(File(p.join(folder, 'INV-000040.pdf')).existsSync(), isTrue);
    expect(File(p.join(folder, 'Timesheet_November_2026.xlsx')).existsSync(), isTrue);
  });

  test('the report says what ran and what failed', () {
    writeSelfTestReport(out, ok: false, checks: ['a'], error: 'boom');
    final j = jsonDecode(File(p.join(out.path, selfTestReportName)).readAsStringSync()) as Map;
    expect(j['ok'], isFalse);
    expect(j['checks'], ['a']);
    expect(j['error'], 'boom');
    writeSelfTestReport(out, ok: true, checks: ['a']);
    final ok = jsonDecode(File(p.join(out.path, selfTestReportName)).readAsStringSync()) as Map;
    expect(ok.containsKey('error'), isFalse);
  });

  test('the offline uploader never uploads', () async {
    expect(() => OfflineUploader().upload(['x'], '/my-files/X'), throwsA(anything));
  });
}
