import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// Loads and saves [AppData].
abstract interface class DataStore {
  Future<AppData> load();
  Future<void> save(AppData data);
  String get location;
}

/// Keeps everything in one JSON file. Each save writes a temporary file and
/// renames it over the old one, and keeps the previous version as `.bak`.
class JsonFileStore implements DataStore {
  JsonFileStore(this.file);

  final File file;

  @override
  String get location => file.path;

  File get _backup => File('${file.path}.bak');

  @override
  Future<AppData> load() async {
    if (!await file.exists()) return AppData();
    final text = await file.readAsString();
    try {
      return AppData.fromJson((jsonDecode(text) as Map).cast());
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('Could not read ${file.path}: $e');
    }
  }

  @override
  Future<void> save(AppData data) async {
    await file.parent.create(recursive: true);
    final text = const JsonEncoder.withIndent('  ').convert(data.toJson());
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    if (await file.exists()) {
      await file.copy(_backup.path);
    }
    await tmp.rename(file.path);
  }
}

/// For tests.
class MemoryStore implements DataStore {
  MemoryStore([AppData? data]) : _json = data == null ? null : jsonEncode(data.toJson());

  String? _json;
  int saves = 0;

  @override
  String get location => 'memory';

  @override
  Future<AppData> load() async =>
      _json == null ? AppData() : AppData.fromJson((jsonDecode(_json!) as Map).cast());

  @override
  Future<void> save(AppData data) async {
    saves++;
    _json = jsonEncode(data.toJson());
  }
}
