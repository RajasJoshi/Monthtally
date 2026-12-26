import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/migrate.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('mt_migrate'));
  tearDown(() async => root.delete(recursive: true));

  test('old folder names for each system', () {
    String names(String path) =>
        oldSupportDirs(Directory(path)).map((d) => p.basename(d.path)).join(',');
    expect(names('/home/r/.local/share/io.github.rajasjoshi.monthtally'),
        'io.github.rajasjoshi.monthtally,io.github.rajasjoshi.invoice_app,io.github.rajasjoshi.invoiceApp');
    expect(names(r'/AppData/Roaming/io.github.rajasjoshi/monthtally'), 'monthtally,invoice_app,invoiceApp');
  });

  test('Linux: copies the old data file to the new folder and name, keeps the old', () async {
    final old = Directory(p.join(root.path, 'io.github.rajasjoshi.invoice_app'))..createSync();
    File(p.join(old.path, oldDataFileName)).writeAsStringSync('{"formatVersion":1}');
    final now = Directory(p.join(root.path, 'io.github.rajasjoshi.monthtally'));
    final from = await migrateFromOldName(now);
    expect(from, p.join(old.path, oldDataFileName));
    expect(File(p.join(now.path, dataFileName)).readAsStringSync(), '{"formatVersion":1}');
    expect(File(p.join(old.path, oldDataFileName)).existsSync(), isTrue);
  });

  test('macOS: old bundle id folder', () async {
    final old = Directory(p.join(root.path, 'io.github.rajasjoshi.invoiceApp'))..createSync();
    File(p.join(old.path, oldDataFileName)).writeAsStringSync('mac');
    final now = Directory(p.join(root.path, 'io.github.rajasjoshi.monthtally'));
    expect(await migrateFromOldName(now), isNotNull);
    expect(File(p.join(now.path, dataFileName)).readAsStringSync(), 'mac');
  });

  test('same folder, old file name', () async {
    final now = Directory(p.join(root.path, 'support'))..createSync();
    File(p.join(now.path, oldDataFileName)).writeAsStringSync('same');
    expect(await migrateFromOldName(now), isNotNull);
    expect(File(p.join(now.path, dataFileName)).readAsStringSync(), 'same');
  });

  test('never overwrites data that is already there', () async {
    final old = Directory(p.join(root.path, 'io.github.rajasjoshi.invoice_app'))..createSync();
    File(p.join(old.path, oldDataFileName)).writeAsStringSync('old');
    final now = Directory(p.join(root.path, 'io.github.rajasjoshi.monthtally'))..createSync();
    File(p.join(now.path, dataFileName)).writeAsStringSync('new');
    expect(await migrateFromOldName(now), isNull);
    expect(File(p.join(now.path, dataFileName)).readAsStringSync(), 'new');
  });

  test('nothing to move', () async {
    final now = Directory(p.join(root.path, 'io.github.rajasjoshi.monthtally'));
    expect(await migrateFromOldName(now), isNull);
    expect(now.existsSync(), isFalse);
  });
}
