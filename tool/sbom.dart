// Writes a CycloneDX 1.6 SBOM (JSON) for one packaged build of Monthtally.
//
//   dart pub deps --json > deps.json
//   flutter --version --machine > flutter.json
//   dart run tool/sbom.dart --deps deps.json --flutter flutter.json \
//       --lock pubspec.lock --pubspec pubspec.yaml --os linux \
//       --artifact monthtally-1.0.0-linux-x64.tar.gz \
//       --bundle build/linux/x64/release/bundle \
//       --out monthtally-1.0.0-linux-x64.cdx.json
//
// It lists the Dart packages the app ships (dev-only packages left out), the
// Flutter framework, engine and Dart SDK it was built with, the bundled
// fonts, and every file in the packaged build with its SHA-256. System
// libraries the build links at run time (GTK on Linux, for example) come from
// the computer it runs on and are not listed.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Packages pulled in only by dev dependencies are not part of the app.
Set<String> shippedPackages(Map<String, Object?> deps) {
  final packages = {
    for (final pkg in (deps['packages'] as List).cast<Map>())
      pkg['name'] as String: pkg.cast<String, Object?>(),
  };
  final root = deps['root'] as String;
  final rootPkg = packages[root]!;
  final start = [
    for (final d in (rootPkg['directDependencies'] ?? rootPkg['dependencies']) as List) d as String,
  ];
  final seen = <String>{};
  final todo = [...start];
  while (todo.isNotEmpty) {
    final name = todo.removeLast();
    if (name == root || !seen.add(name)) continue;
    final pkg = packages[name];
    if (pkg == null) continue;
    todo.addAll(((pkg['dependencies'] ?? const []) as List).cast<String>());
  }
  return seen;
}

String _sha256(File f) => sha256.convert(f.readAsBytesSync()).toString();

String _uuid(Random r) {
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

Map<String, Object?> buildSbom({
  required Map<String, Object?> deps,
  required Map<String, Object?> flutter,
  required String lockYaml,
  required String pubspecYaml,
  required String os,
  required File artifact,
  required Directory bundle,
  required Directory fontsDir,
  required DateTime timestamp,
  Random? random,
}) {
  final pubspec = loadYaml(pubspecYaml) as Map;
  final appVersion = (pubspec['version'] as String).split('+').first;
  final appRef = 'monthtally@$appVersion';
  final lock = (loadYaml(lockYaml) as Map)['packages'] as Map;
  final allDeps = {
    for (final pkg in (deps['packages'] as List).cast<Map>()) pkg['name'] as String: pkg,
  };
  final shipped = shippedPackages(deps).toList()..sort();
  final rootEntry = allDeps[deps['root']]!;
  final directNames = ((rootEntry['directDependencies'] ?? rootEntry['dependencies']) as List)
      .cast<String>()
      .toSet();

  final flutterVersion = flutter['frameworkVersion'] as String;
  const flutterRef = 'flutter-sdk';
  String refOf(String pkg) => (allDeps[pkg]?['source'] == 'sdk') ? flutterRef : 'pub:$pkg';

  final components = <Map<String, Object?>>[
    {
      'type': 'framework',
      'bom-ref': flutterRef,
      'name': 'flutter',
      'version': flutterVersion,
      'description':
          'Flutter framework and its SDK packages '
          '(${[for (final s in shipped)
            if (refOf(s) == flutterRef) s].join(', ')})',
      'licenses': [
        {
          'license': {'id': 'BSD-3-Clause'},
        },
      ],
      'externalReferences': [
        {'type': 'vcs', 'url': 'https://github.com/flutter/flutter'},
      ],
      'properties': [
        {'name': 'flutter:frameworkRevision', 'value': '${flutter['frameworkRevision']}'},
        {'name': 'flutter:channel', 'value': '${flutter['channel']}'},
      ],
    },
    {
      'type': 'framework',
      'bom-ref': 'flutter-engine',
      'name': 'flutter-engine',
      'version': '${flutter['engineRevision']}',
      'description': 'Flutter engine built into the app (from the Flutter SDK)',
      'licenses': [
        {
          'license': {'id': 'BSD-3-Clause'},
        },
      ],
      'properties': [
        {'name': 'flutter:engineContentHash', 'value': '${flutter['engineContentHash']}'},
      ],
    },
    {
      'type': 'platform',
      'bom-ref': 'dart-sdk',
      'name': 'dart-sdk',
      'version': '${flutter['dartSdkVersion']}',
      'licenses': [
        {
          'license': {'id': 'BSD-3-Clause'},
        },
      ],
    },
  ];

  for (final name in shipped) {
    if (refOf(name) == flutterRef) continue;
    final d = allDeps[name]!;
    final l = lock[name] as Map?;
    final version = '${d['version']}';
    final hosted = d['source'] == 'hosted';
    final hash = (l?['description'] is Map) ? (l!['description'] as Map)['sha256'] : null;
    components.add({
      'type': 'library',
      'bom-ref': 'pub:$name',
      'name': name,
      'version': version,
      'scope': 'required',
      if (hosted) 'purl': 'pkg:pub/$name@$version',
      if (hash != null)
        'hashes': [
          {'alg': 'SHA-256', 'content': '$hash'},
        ],
      if (hosted)
        'externalReferences': [
          {'type': 'distribution', 'url': 'https://pub.dev/packages/$name/versions/$version'},
        ],
      'properties': [
        {'name': 'pub:dependency', 'value': directNames.contains(name) ? 'direct' : 'transitive'},
      ],
    });
  }

  final fonts = fontsDir.listSync().whereType<File>().where((f) => f.path.endsWith('.ttf')).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final f in fonts) {
    components.add({
      'type': 'file',
      'bom-ref': 'font:${p.basename(f.path)}',
      'name': p.basename(f.path),
      'description': 'Ubuntu font family, bundled for the invoice PDF',
      'licenses': [
        {
          'license': {'id': 'Ubuntu-font-1.0'},
        },
      ],
      'hashes': [
        {'alg': 'SHA-256', 'content': _sha256(f)},
      ],
    });
  }

  final files = bundle.listSync(recursive: true, followLinks: false).whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final f in files) {
    final rel = p.posix.joinAll(p.split(p.relative(f.path, from: bundle.path)));
    components.add({
      'type': 'file',
      'bom-ref': 'file:$rel',
      'name': rel,
      'hashes': [
        {'alg': 'SHA-256', 'content': _sha256(f)},
      ],
    });
  }

  final root = deps['root'] as String;
  final rootPkg = allDeps[root]!;
  final direct = ((rootPkg['directDependencies'] ?? rootPkg['dependencies']) as List)
      .cast<String>()
      .where(shipped.contains)
      .map(refOf)
      .toSet();
  final graph = <Map<String, Object?>>[
    {
      'ref': appRef,
      'dependsOn': ({
        ...direct,
        'flutter-engine',
        'dart-sdk',
        for (final f in fonts) 'font:${p.basename(f.path)}',
      }.toList()..sort()),
    },
    {'ref': flutterRef, 'dependsOn': <String>[]},
    for (final name in shipped)
      if (refOf(name) != flutterRef)
        {
          'ref': 'pub:$name',
          'dependsOn': ({
            for (final d in ((allDeps[name]!['dependencies'] ?? const []) as List).cast<String>())
              if (shipped.contains(d)) refOf(d),
          }.toList()..sort()),
        },
  ];

  return {
    r'$schema': 'http://cyclonedx.org/schema/bom-1.6.schema.json',
    'bomFormat': 'CycloneDX',
    'specVersion': '1.6',
    'serialNumber': 'urn:uuid:${_uuid(random ?? Random.secure())}',
    'version': 1,
    'metadata': {
      'timestamp': timestamp.toUtc().toIso8601String().replaceFirst(RegExp(r'\.\d+Z$'), 'Z'),
      'tools': {
        'components': [
          {'type': 'application', 'name': 'monthtally tool/sbom.dart', 'version': appVersion},
        ],
      },
      'component': {
        'type': 'application',
        'bom-ref': appRef,
        'name': 'monthtally',
        'version': appVersion,
        'description': 'Monthtally $appVersion for $os: ${p.basename(artifact.path)}',
        'hashes': [
          {'alg': 'SHA-256', 'content': _sha256(artifact)},
        ],
        'properties': [
          {'name': 'monthtally:os', 'value': os},
          {'name': 'monthtally:artifact', 'value': p.basename(artifact.path)},
        ],
      },
      'properties': [
        {
          'name': 'monthtally:note',
          'value':
              'System libraries loaded at run time (for example GTK on Linux) '
              'come from the computer the app runs on and are not listed.',
        },
      ],
    },
    'components': components,
    'dependencies': graph,
  };
}

/// Reads a JSON object from a file, ignoring any text printed around it
/// (the flutter tool can print notices before its JSON).
Map<String, Object?> readJsonObject(String path) {
  final text = File(path).readAsStringSync();
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end < start) throw FormatException('No JSON object in $path');
  return (jsonDecode(text.substring(start, end + 1)) as Map).cast();
}

Future<void> main(List<String> args) async {
  final opts = <String, String>{};
  for (var i = 0; i + 1 < args.length; i += 2) {
    if (!args[i].startsWith('--')) break;
    opts[args[i].substring(2)] = args[i + 1];
  }
  const needed = ['deps', 'flutter', 'lock', 'pubspec', 'os', 'artifact', 'bundle', 'out'];
  final missing = needed.where((k) => !opts.containsKey(k)).toList();
  if (missing.isNotEmpty) {
    stderr.writeln('Missing: ${missing.map((m) => '--$m').join(' ')}');
    exitCode = 64;
    return;
  }
  // SOURCE_DATE_EPOCH, when set, fixes the timestamp (the release sets it to
  // the tagged commit's time).
  final epoch = int.tryParse(Platform.environment['SOURCE_DATE_EPOCH'] ?? '');
  final sbom = buildSbom(
    deps: readJsonObject(opts['deps']!),
    flutter: readJsonObject(opts['flutter']!),
    lockYaml: File(opts['lock']!).readAsStringSync(),
    pubspecYaml: File(opts['pubspec']!).readAsStringSync(),
    os: opts['os']!,
    artifact: File(opts['artifact']!),
    bundle: Directory(opts['bundle']!),
    fontsDir: Directory(opts['fonts'] ?? 'assets/fonts'),
    timestamp: epoch == null
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(epoch * 1000, isUtc: true),
  );
  File(opts['out']!).writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(sbom)}\n');
  final count = (sbom['components'] as List).length;
  stdout.writeln('Wrote ${opts['out']} ($count components)');
}
