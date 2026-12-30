import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/app_controller.dart';
import 'package:monthtally/src/backups.dart';
import 'package:monthtally/src/models.dart';
import 'package:monthtally/src/store.dart';
import 'package:path/path.dart' as p;

import 'app_controller_test.dart' show FakeUploader;
import 'helpers.dart';

void main() {
  late Directory dir;
  late File data;
  var now = DateTime(2026, 12, 29, 9, 0, 0);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mt_backups');
    data = File(p.join(dir.path, 'monthtally_data.json'));
    now = DateTime(2026, 12, 29, 9, 0, 0);
  });
  tearDown(() async => dir.delete(recursive: true));

  Backups backups({int keep = 30}) => Backups(data, keep: keep, clock: () => now);

  test('no data file yet, no backup', () async {
    expect(await backups().backUp(), isNull);
    expect(await backups().list(), isEmpty);
  });

  test('a dated copy next to the data file, only when it changed', () async {
    data.writeAsStringSync('{"formatVersion":3}');
    final b = backups();
    final first = await b.backUp();
    expect(p.basename(first!.path), 'monthtally_data_2026-12-29_090000.json');
    expect(p.dirname(first.path), p.join(dir.path, 'backups'));
    expect(first.readAsStringSync(), '{"formatVersion":3}');
    now = now.add(const Duration(hours: 1));
    expect(await b.backUp(), isNull, reason: 'same as the newest copy');
    data.writeAsStringSync('{"formatVersion":3,"x":1}');
    expect(await b.backUp(), isNotNull);
    final list = await b.list();
    expect(list.map((x) => x.takenAt.hour), [10, 9], reason: 'newest first');
  });

  test('two copies in the same second both stay', () async {
    final b = backups();
    data.writeAsStringSync('a');
    await b.backUp();
    data.writeAsStringSync('b');
    final second = await b.backUp();
    expect(p.basename(second!.path), 'monthtally_data_2026-12-29_090000_2.json');
    expect((await b.list()).first.name, p.basename(second.path));
  });

  test('only the newest copies are kept', () async {
    final b = backups(keep: 3);
    for (var i = 0; i < 5; i++) {
      data.writeAsStringSync('$i');
      now = now.add(const Duration(days: 1));
      await b.backUp();
    }
    final list = await b.list();
    expect(list, hasLength(3));
    expect(list.map((x) => x.file.readAsStringSync()), ['4', '3', '2']);
  });

  test('other files in the folder are left alone', () async {
    final folder = Directory(p.join(dir.path, 'backups'))..createSync();
    File(p.join(folder.path, 'notes.txt')).writeAsStringSync('mine');
    data.writeAsStringSync('a');
    await backups(keep: 1).backUp();
    expect(File(p.join(folder.path, 'notes.txt')).existsSync(), isTrue);
  });

  group('with the app', () {
    AppController controller() => AppController(
          store: JsonFileStore(data),
          backups: backups(),
          defaultOutputDir: p.join(dir.path, 'Invoices'),
          fontLoader: testFonts,
          uploaderFactory: (_) => FakeUploader(),
          clock: () => now,
        );

    test('start-up backs up, and a restore brings the old data back (and can be undone)',
        () async {
      final c = controller();
      await c.load();
      expect(c.lastBackup, isNull, reason: 'nothing to back up on the very first start');
      await c.saveClient(sampleClient());

      now = now.add(const Duration(days: 1));
      final again = controller();
      await again.load();
      expect(again.lastBackup, isNotNull);
      final firstBackup = (await again.backups!.list()).single;

      await again.saveClient(Client(id: 'c2', name: 'Globex'));
      expect(again.clients, hasLength(2));
      now = now.add(const Duration(minutes: 5));
      final before = again.generation;
      await again.restoreBackup(firstBackup);
      expect(again.clients.map((x) => x.name), ['Example Energy Pvt. Ltd.']);
      expect(again.generation, greaterThan(before));

      // The data from just before the restore is the newest backup now.
      final newest = (await again.backups!.list()).first;
      expect(jsonDecode(newest.file.readAsStringSync())['clients'], hasLength(2));
    });

    test('a backup that can\'t be read is not restored', () async {
      final c = controller();
      await c.load();
      await c.saveClient(sampleClient());
      final folder = Directory(p.join(dir.path, 'backups'))..createSync();
      final bad = File(p.join(folder.path, 'monthtally_data_2026-12-01_080000.json'))
        ..writeAsStringSync('{not json');
      final info = (await c.backups!.list()).firstWhere((b) => b.file.path == bad.path);
      await expectLater(c.restoreBackup(info), throwsFormatException);
      expect(c.clients, hasLength(1), reason: 'data untouched');
    });

    test('a backup from a newer version is not restored', () async {
      final c = controller();
      await c.load();
      final folder = Directory(p.join(dir.path, 'backups'))..createSync();
      File(p.join(folder.path, 'monthtally_data_2026-12-01_080000.json'))
          .writeAsStringSync('{"formatVersion":99}');
      final info = (await c.backups!.list()).single;
      await expectLater(c.restoreBackup(info), throwsFormatException);
    });
  });
}
