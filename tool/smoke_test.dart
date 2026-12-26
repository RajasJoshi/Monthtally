// Runs one packaged build of Monthtally in self-test mode and checks the
// result. The release workflow runs this on each system after unpacking the
// archive it is about to publish.
//
//   dart run tool/smoke_test.dart <unpacked build folder>
//
// On Linux, run it under a display (the workflow uses xvfb-run).
import 'dart:convert';
import 'dart:io';

/// Where the app's program is inside an unpacked build.
String appBinary(String dir, String os) => switch (os) {
  'linux' => '$dir/monthtally',
  'macos' => '$dir/monthtally.app/Contents/MacOS/monthtally',
  'windows' => '$dir\\monthtally.exe',
  _ => throw UnsupportedError('No build for $os'),
};

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Usage: dart run tool/smoke_test.dart <unpacked build folder>');
    exitCode = 64;
    return;
  }
  final bin = appBinary(Directory(args.single).absolute.path, Platform.operatingSystem);
  if (!File(bin).existsSync()) {
    stderr.writeln('Not found: $bin');
    exitCode = 1;
    return;
  }
  final out = await Directory.systemTemp.createTemp('monthtally_smoke');
  stdout.writeln('Running $bin');
  final proc = await Process.start(
    bin,
    const [],
    environment: {'MONTHTALLY_SELF_TEST': out.path},
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await proc.exitCode.timeout(
    const Duration(minutes: 3),
    onTimeout: () {
      proc.kill();
      return -1;
    },
  );
  final report = File('${out.path}${Platform.pathSeparator}self-test.json');
  final Map? j = report.existsSync() ? jsonDecode(report.readAsStringSync()) as Map : null;
  stdout.writeln(j == null ? 'No self-test report' : const JsonEncoder.withIndent('  ').convert(j));
  if (code != 0 || j?['ok'] != true) {
    stderr.writeln('Self-test failed (exit code $code)');
    exitCode = 1;
    return;
  }
  stdout.writeln('Self-test passed: ${(j!['checks'] as List).length} checks');
  await out.delete(recursive: true);
}
