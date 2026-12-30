import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'src/app_controller.dart';
import 'src/backups.dart';
import 'src/export/invoice_pdf.dart';
import 'src/migrate.dart';
import 'src/self_test.dart';
import 'src/store.dart';
import 'src/ui/home.dart';

Future<InvoiceFonts> loadBundledFonts() async => InvoiceFonts(
      regular: await rootBundle.load('assets/fonts/Ubuntu-Regular.ttf'),
      bold: await rootBundle.load('assets/fonts/Ubuntu-Bold.ttf'),
      light: await rootBundle.load('assets/fonts/Ubuntu-Light.ttf'),
    );

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final selfTest = Platform.environment[selfTestEnv] ?? '';
  if (selfTest.isNotEmpty) return _selfTest(Directory(selfTest));
  final support = await getApplicationSupportDirectory();
  Directory docs;
  try {
    docs = await getApplicationDocumentsDirectory();
  } catch (_) {
    // Some minimal Linux setups have no XDG documents folder.
    docs = Directory(p.join(support.path, 'Documents'));
  }
  String? movedFrom;
  try {
    movedFrom = await migrateFromOldName(support);
  } catch (_) {
    // Leave the old data where it is; the app starts empty and says nothing
    // was moved, so it can be tried again.
  }
  _run(support, docs, movedFrom);
}

void _run(Directory support, Directory docs, String? movedFrom) {
  final dataFile = File(p.join(support.path, dataFileName));
  final controller = AppController(
    store: JsonFileStore(dataFile),
    backups: Backups(dataFile),
    defaultOutputDir: p.join(docs.path, 'Invoices'),
    fontLoader: loadBundledFonts,
  )..startupNotice = movedFrom == null
      ? null
      : 'Your data was copied from the app\'s old name ($movedFrom). '
          'The old file is still there.';
  runApp(MonthtallyApp(controller: controller));
  controller.load();
}

/// Checks this build end to end, then exits: 0 if every check passed.
/// Touches nothing outside [out], and never uploads.
Future<void> _selfTest(Directory out) async {
  final checks = <String>[];
  final errors = <String>[];
  // Any framework error (a layout or paint failure, say) fails the test too.
  FlutterError.onError = (d) => errors.add(d.exceptionAsString());
  try {
    await Future(() async {
      // The plugins' native side answers (nothing is written there).
      await getApplicationSupportDirectory();
      checks.add('path_provider answers');
      final c = selfTestController(out, fontLoader: loadBundledFonts);
      checks.addAll(await runSelfChecks(c, out));
      // The window opens and draws its first frame in this build.
      runApp(MonthtallyApp(controller: c));
      await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
      checks.add('window drew its first frame');
    }).timeout(const Duration(seconds: 90));
  } catch (e) {
    errors.add('$e');
  }
  final ok = errors.isEmpty;
  try {
    writeSelfTestReport(out, ok: ok, checks: checks, error: ok ? null : errors.join('\n'));
  } catch (e) {
    stderr.writeln('Could not write the self-test report: $e');
    exit(2);
  }
  stdout.writeln(ok ? 'Self-test passed' : 'Self-test failed: ${errors.join('; ')}');
  exit(ok ? 0 : 1);
}
