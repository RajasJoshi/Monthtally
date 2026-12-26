import 'dart:io';

import 'package:path/path.dart' as p;

/// The data file's name since the app is called Monthtally.
const dataFileName = 'monthtally_data.json';

/// The data file's name before the rename (the app was "invoice_app").
const oldDataFileName = 'invoice_app_data.json';

/// Where the app kept its data before the rename. The system names the
/// app's folder after the app id, so only the last part changes:
/// * Linux: ~/.local/share/io.github.rajasjoshi.invoice_app
/// * macOS: ~/Library/Application Support/io.github.rajasjoshi.invoiceApp
/// * Windows: %APPDATA%\io.github.rajasjoshi\invoice_app
List<Directory> oldSupportDirs(Directory current) {
  final base = p.basename(current.path);
  final names = <String>{
    base,
    base.replaceAll('monthtally', 'invoice_app'),
    base.replaceAll('monthtally', 'invoiceApp'),
  };
  return [for (final n in names) Directory(p.join(current.parent.path, n))];
}

/// On the first start after the rename, copies the old data file into
/// [current] under the new name. The old file is left where it was. Does
/// nothing when [current] already has a data file. Returns the path it
/// copied from, or null.
Future<String?> migrateFromOldName(Directory current, {List<Directory>? from}) async {
  final target = File(p.join(current.path, dataFileName));
  if (await target.exists()) return null;
  for (final dir in from ?? oldSupportDirs(current)) {
    final old = File(p.join(dir.path, oldDataFileName));
    if (!await old.exists()) continue;
    await current.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await old.copy(tmp.path);
    await tmp.rename(target.path);
    return old.path;
  }
  return null;
}
