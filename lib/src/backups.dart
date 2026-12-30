import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';

/// Local backups of the data file, in a `backups` folder next to it.
///
/// Each time the app starts, a dated copy of the data file is made there,
/// unless it is the same as the newest copy. The newest [keep] copies are
/// kept and older ones removed. Nothing is uploaded anywhere.
class Backups {
  Backups(this.dataFile, {this.keep = 30, DateTime Function()? clock})
    : clock = clock ?? DateTime.now;

  final File dataFile;
  final int keep;
  final DateTime Function() clock;

  Directory get folder =>
      Directory(p.join(p.dirname(dataFile.path), 'backups'));

  static final _name = RegExp(
    r'^monthtally_data_(\d{4})-(\d{2})-(\d{2})_(\d{2})(\d{2})(\d{2})(?:_(\d+))?\.json$',
  );

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// `monthtally_data_2026-12-29_214702.json`
  String _nameFor(DateTime t) =>
      'monthtally_data_${t.year}-${_two(t.month)}-${_two(t.day)}_'
      '${_two(t.hour)}${_two(t.minute)}${_two(t.second)}.json';

  /// All backups, newest first.
  Future<List<BackupInfo>> list() async => listSync();

  /// The same, read straight away (a folder of at most a few dozen files),
  /// for the Settings page.
  List<BackupInfo> listSync() {
    if (!folder.existsSync()) return [];
    final out = <BackupInfo>[];
    for (final e in folder.listSync()) {
      if (e is! File) continue;
      final m = _name.firstMatch(p.basename(e.path));
      if (m == null) continue;
      int g(int i) => int.parse(m.group(i)!);
      out.add(
        BackupInfo(
          e,
          DateTime(g(1), g(2), g(3), g(4), g(5), g(6)),
          e.lengthSync(),
          int.tryParse(m.group(7) ?? '') ?? 0,
        ),
      );
    }
    out.sort((a, b) {
      final c = b.takenAt.compareTo(a.takenAt);
      return c != 0 ? c : b.sequence.compareTo(a.sequence);
    });
    return out;
  }

  /// Copies the data file into the backups folder. Returns the new copy, or
  /// null when there is no data file yet or it is the same as the newest
  /// copy. Removes all but the newest [keep] copies.
  Future<File?> backUp() async {
    if (!await dataFile.exists()) return null;
    final bytes = await dataFile.readAsBytes();
    final existing = await list();
    if (existing.isNotEmpty &&
        _same(await existing.first.file.readAsBytes(), bytes)) {
      return null;
    }
    await folder.create(recursive: true);
    final now = clock();
    var target = File(p.join(folder.path, _nameFor(now)));
    for (var n = 2; await target.exists(); n++) {
      target = File(
        p.join(folder.path, _nameFor(now).replaceFirst('.json', '_$n.json')),
      );
    }
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
    await _prune();
    return target;
  }

  Future<void> _prune() async {
    final all = await list();
    for (final old in all.skip(keep)) {
      await old.file.delete();
    }
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Reads a backup, to check it before restoring it. Throws a
  /// [FormatException] if it can't be read or is from a newer app version.
  Future<AppData> read(BackupInfo backup) async {
    try {
      return AppData.fromJson(
        (jsonDecode(await backup.file.readAsString()) as Map).cast(),
      );
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException(
        '${p.basename(backup.file.path)} could not be read: $e',
      );
    }
  }

  /// Puts [backup] back as the data file. The data file as it is now is
  /// backed up first, so a restore can itself be undone. Returns that copy
  /// (null when it was already the same as the newest backup).
  Future<File?> restore(BackupInfo backup) async {
    await read(backup);
    final before = await backUp();
    await dataFile.parent.create(recursive: true);
    final tmp = File('${dataFile.path}.restore');
    await backup.file.copy(tmp.path);
    await tmp.rename(dataFile.path);
    return before;
  }
}

/// One backup file.
class BackupInfo {
  BackupInfo(this.file, this.takenAt, this.bytes, [this.sequence = 0]);
  final File file;

  /// When it was made, by the computer's clock.
  final DateTime takenAt;
  final int bytes;

  /// 0, or 2, 3… for copies made in the same second.
  final int sequence;

  String get name => p.basename(file.path);
}
