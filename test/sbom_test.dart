import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../tool/sbom.dart';

void main() {
  final deps = <String, Object?>{
    'root': 'monthtally',
    'packages': [
      {
        'name': 'monthtally',
        'version': '1.0.0+1',
        'kind': 'root',
        'source': 'root',
        'dependencies': ['flutter', 'pdf', 'flutter_lints'],
        'directDependencies': ['flutter', 'pdf'],
        'devDependencies': ['flutter_lints'],
      },
      {
        'name': 'flutter',
        'version': '0.0.0',
        'kind': 'direct',
        'source': 'sdk',
        'dependencies': ['sky_engine', 'meta'],
      },
      {
        'name': 'sky_engine',
        'version': '0.0.0',
        'kind': 'transitive',
        'source': 'sdk',
        'dependencies': [],
      },
      {
        'name': 'pdf',
        'version': '3.12.0',
        'kind': 'direct',
        'source': 'hosted',
        'dependencies': ['meta'],
      },
      {
        'name': 'meta',
        'version': '1.17.0',
        'kind': 'transitive',
        'source': 'hosted',
        'dependencies': [],
      },
      {
        'name': 'flutter_lints',
        'version': '6.0.0',
        'kind': 'dev',
        'source': 'hosted',
        'dependencies': ['lints'],
      },
      {
        'name': 'lints',
        'version': '6.0.0',
        'kind': 'transitive',
        'source': 'hosted',
        'dependencies': [],
      },
    ],
  };
  const lock = '''
packages:
  pdf:
    dependency: "direct main"
    description:
      name: pdf
      sha256: "aaaa"
      url: "https://pub.dev"
    source: hosted
    version: "3.12.0"
  meta:
    dependency: transitive
    description:
      name: meta
      sha256: "bbbb"
      url: "https://pub.dev"
    source: hosted
    version: "1.17.0"
''';
  const flutter = {
    'frameworkVersion': '3.50.4',
    'frameworkRevision': 'abc',
    'channel': 'stable',
    'engineRevision': 'def',
    'engineContentHash': 'ghi',
    'dartSdkVersion': '3.14.4',
  };

  test('dev-only packages are left out of what ships', () {
    expect(shippedPackages(deps), {'flutter', 'sky_engine', 'pdf', 'meta'});
  });

  test('the SBOM lists packages, the SDK, fonts and every packaged file', () async {
    final tmp = await Directory.systemTemp.createTemp('mt_sbom');
    addTearDown(() => tmp.delete(recursive: true));
    final bundle = Directory(p.join(tmp.path, 'bundle', 'lib'))..createSync(recursive: true);
    File(p.join(bundle.path, 'libapp.so')).writeAsStringSync('abc');
    final artifact = File(p.join(tmp.path, 'monthtally-1.0.0-linux-x64.tar.gz'))
      ..writeAsStringSync('archive');
    final sbom = buildSbom(
      deps: deps,
      flutter: flutter,
      lockYaml: lock,
      pubspecYaml: 'name: monthtally\nversion: 1.0.0+1\n',
      os: 'linux',
      artifact: artifact,
      bundle: bundle.parent,
      fontsDir: Directory('assets/fonts'),
      timestamp: DateTime.utc(2026, 12, 26, 10),
      random: Random(1),
    );
    expect(sbom['bomFormat'], 'CycloneDX');
    expect(sbom['specVersion'], '1.6');
    expect((sbom['metadata'] as Map)['timestamp'], '2026-12-26T10:00:00Z');
    final comps = (sbom['components'] as List).cast<Map>();
    Map byRef(String r) => comps.firstWhere((c) => c['bom-ref'] == r);
    expect(byRef('pub:pdf')['purl'], 'pkg:pub/pdf@3.12.0');
    expect(byRef('pub:pdf')['hashes'], [
      {'alg': 'SHA-256', 'content': 'aaaa'},
    ]);
    expect(byRef('pub:meta')['properties'], [
      {'name': 'pub:dependency', 'value': 'transitive'},
    ]);
    expect(byRef('flutter-sdk')['version'], '3.50.4');
    expect(comps.where((c) => c['name'] == 'flutter_lints' || c['name'] == 'lints'), isEmpty);
    expect(
      comps.where((c) => c['bom-ref'] == 'pub:sky_engine'),
      isEmpty,
      reason: 'SDK packages are covered by the flutter component',
    );
    // sha256 of "abc"
    expect(byRef('file:lib/libapp.so')['hashes'], [
      {
        'alg': 'SHA-256',
        'content': 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      },
    ]);
    expect(comps.where((c) => (c['bom-ref'] as String).startsWith('font:')), hasLength(3));
    final graph = (sbom['dependencies'] as List).cast<Map>();
    final app = graph.firstWhere((g) => g['ref'] == 'monthtally@1.0.0');
    expect(app['dependsOn'], containsAll(['flutter-sdk', 'pub:pdf', 'dart-sdk']));
    expect(graph.firstWhere((g) => g['ref'] == 'pub:pdf')['dependsOn'], ['pub:meta']);
  });
}
