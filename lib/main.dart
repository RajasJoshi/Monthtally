import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'src/app_controller.dart';
import 'src/export/invoice_pdf.dart';
import 'src/migrate.dart';
import 'src/store.dart';
import 'src/ui/home.dart';

Future<InvoiceFonts> loadBundledFonts() async => InvoiceFonts(
      regular: await rootBundle.load('assets/fonts/Ubuntu-Regular.ttf'),
      bold: await rootBundle.load('assets/fonts/Ubuntu-Bold.ttf'),
      light: await rootBundle.load('assets/fonts/Ubuntu-Light.ttf'),
    );

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
  final controller = AppController(
    store: JsonFileStore(File(p.join(support.path, dataFileName))),
    defaultOutputDir: p.join(docs.path, 'Invoices'),
    fontLoader: loadBundledFonts,
  )..startupNotice = movedFrom == null
      ? null
      : 'Your data was copied from the app\'s old name ($movedFrom). '
          'The old file is still there.';
  runApp(MonthtallyApp(controller: controller));
  controller.load();
}
