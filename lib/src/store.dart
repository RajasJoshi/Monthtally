import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// Loads and saves [AppData].
abstract interface class DataStore {
  Future<AppData> load();
  Future<void> save(AppData data);
  String get location;

  /// Keeps a copy of the file as it is now, next to it with [suffix] added,
  /// unless that copy already exists. Used before moving to a new format.
  Future<void> keepCopy(String suffix);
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

  @override
  Future<void> keepCopy(String suffix) async {
    final copy = File('${file.path}$suffix');
    if (await file.exists() && !await copy.exists()) await file.copy(copy.path);
  }
}

/// For tests.
class MemoryStore implements DataStore {
  MemoryStore([AppData? data]) : _json = data == null ? null : jsonEncode(data.toJson());

  /// A store holding this exact JSON text, e.g. an older format.
  MemoryStore.raw(String json) : _json = json;

  final copies = <String, String?>{};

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

  @override
  Future<void> keepCopy(String suffix) async => copies.putIfAbsent(suffix, () => _json);
}
