import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/upload/proton_drive_cli.dart';
import 'package:monthtally/src/upload/uploader.dart';

/// Plays back canned CLI answers and records every call.
class FakeCli implements CliRunner {
  FakeCli(this.respond);

  final CliOutput Function(List<String> args) respond;
  final calls = <List<String>>[];
  String? executableUsed;
  bool missing = false;
  List<String> stdoutLines = const [];

  @override
  Future<CliOutput> run(String executable, List<String> args,
      {void Function(String line)? onStdoutLine, Duration? timeout}) async {
    executableUsed = executable;
    if (missing) throw const ProcessException('proton-drive', [], 'No such file or directory', 2);
    calls.add(args);
    for (final l in stdoutLines) {
      onStdoutLine?.call(l);
    }
    return respond(args);
  }
}

const ok = CliOutput(0, '{}\n', '');
const signedOut = CliOutput(1, '', 'You need to login first\n');
const notFound = CliOutput(1, '', 'Node not found: Invoices\n');

void main() {
  group('upload', () {
    test('runs filesystem upload with JSON, strategies and every file', () async {
      final cli = FakeCli((_) => const CliOutput(
          0,
          '{"transferredItems":2,"transferredBytes":51234,"skippedItems":0,"failedItems":0,"failures":[]}\n',
          ''));
      final up = ProtonDriveCliUploader(
          executable: '/opt/pd/proton-drive', fileConflictStrategy: 'skip', runner: cli);
      final r = await up.upload(['/out/a.xlsx', '/out/b.pdf'], '/my-files/Invoices/2026-12');
      expect(cli.executableUsed, '/opt/pd/proton-drive');
      expect(cli.calls.single, [
        'filesystem', 'upload', '--json',
        '--file-conflict-strategy', 'skip',
        '--folder-conflict-strategy', 'merge',
        '--skip-thumbnails',
        '/out/a.xlsx', '/out/b.pdf',
        '/my-files/Invoices/2026-12',
      ]);
      expect(r.ok, isTrue);
      expect(r.uploaded, 2);
      expect(r.bytes, 51234);
    });

    test('skipped files (same content) still count as success', () async {
      final cli = FakeCli((_) => const CliOutput(0,
          '{"transferredItems":0,"transferredBytes":0,"skippedItems":2,"failedItems":0,"failures":[]}', ''));
      final r = await ProtonDriveCliUploader(runner: cli).upload(['/a', '/b'], '/my-files/X');
      expect(r.ok, isTrue);
      expect(r.skipped, 2);
    });

    test('reports failures from the summary even when the exit code is 1', () async {
      final cli = FakeCli((_) => CliOutput(
          1,
          '${jsonEncode({
            'transferredItems': 1,
            'transferredBytes': 10,
            'skippedItems': 0,
            'failedItems': 1,
            'failures': [
              {'name': 'b.pdf', 'error': 'ValidationError: Insufficient storage'}
            ],
          })}\n',
          '1 item(s) failed to upload\n'));
      final r = await ProtonDriveCliUploader(runner: cli).upload(['/a', '/b.pdf'], '/my-files/X');
      expect(r.ok, isFalse);
      expect(r.failures.single.name, 'b.pdf');
      expect(r.failures.single.error, contains('Insufficient storage'));
    });

    test('signed out becomes an UploadException with signedOut', () async {
      final up = ProtonDriveCliUploader(runner: FakeCli((_) => signedOut));
      await expectLater(
        up.upload(['/a'], '/my-files/X'),
        throwsA(isA<UploadException>().having((e) => e.state, 'state', DriveState.signedOut)),
      );
    });

    test('other errors keep the CLI message, skipping a stack-trace banner', () async {
      final up = ProtonDriveCliUploader(
          runner: FakeCli((_) => const CliOutput(1, '', '===============\nError: boom\n    at x\n')));
      await expectLater(
        up.upload(['/a'], '/my-files/X'),
        throwsA(isA<UploadException>().having((e) => e.message, 'message', 'Error: boom')),
      );
    });

    test('nothing to upload runs nothing', () async {
      final cli = FakeCli((_) => ok);
      final r = await ProtonDriveCliUploader(runner: cli).upload([], '/my-files/X');
      expect(r.ok, isTrue);
      expect(cli.calls, isEmpty);
    });

    test('missing program says how to fix it', () async {
      final cli = FakeCli((_) => ok)..missing = true;
      await expectLater(
        ProtonDriveCliUploader(runner: cli).upload(['/a'], '/my-files/X'),
        throwsA(isA<UploadException>()
            .having((e) => e.state, 'state', DriveState.toolMissing)
            .having((e) => e.message, 'message', contains('Settings'))),
      );
    });
  });

  group('checkTool', () {
    Future<DriveStatus> tool(CliOutput o) =>
        ProtonDriveCliUploader(runner: FakeCli((_) => o)).checkTool();

    test('runs version and accepts 0.8.0 or newer', () async {
      final cli = FakeCli((_) => const CliOutput(0, 'Proton Drive CLI cli-drive@0.9.0\n', ''));
      final s = await ProtonDriveCliUploader(runner: cli).checkTool();
      expect(cli.calls.single, ['version']);
      expect(s.state, DriveState.ready);
      expect(s.message, 'proton-drive 0.9.0');
    });

    test('0.7.0 has no version command: too old', () async {
      final s = await tool(const CliOutput(1, '', 'Command not found: version \n'));
      expect(s.state, DriveState.toolTooOld);
      expect(s.message, contains('needs 0.8.0 or newer'));
      expect(s.canUpload, isFalse);
    });

    test('an old version number: too old', () async {
      final s = await tool(const CliOutput(0, 'Proton Drive CLI cli-drive@0.7.5\n', ''));
      expect(s.state, DriveState.toolTooOld);
      expect(s.message, contains('0.7.5'));
    });

    test('newer than tested still works, with a note', () async {
      final s = await tool(const CliOutput(0, 'Proton Drive CLI cli-drive@1.0.0\n', ''));
      expect(s.state, DriveState.ready);
      expect(s.message, contains('newer than 0.9.0'));
    });

    test('unreadable version is let through', () async {
      final s = await tool(const CliOutput(0, 'something else', ''));
      expect(s.state, DriveState.ready);
    });

    test('missing program', () async {
      final cli = FakeCli((_) => ok)..missing = true;
      final s = await ProtonDriveCliUploader(runner: cli).checkTool();
      expect(s.state, DriveState.toolMissing);
      expect(s.message, contains('proton.me/download/drive/cli'));
    });
  });

  group('checkStatus', () {
    Future<DriveStatus> status(CliOutput o) =>
        ProtonDriveCliUploader(runner: FakeCli((_) => o)).checkStatus('/my-files/Invoices');

    test('maps CLI answers to states', () async {
      expect((await status(ok)).state, DriveState.ready);
      expect((await status(signedOut)).state, DriveState.signedOut);
      expect((await status(notFound)).state, DriveState.folderMissing);
      expect((await status(const CliOutput(1, '', 'Network down'))).state, DriveState.error);
    });

    test('uses filesystem info --json', () async {
      final cli = FakeCli((_) => ok);
      await ProtonDriveCliUploader(runner: cli).checkStatus('/my-files/Invoices');
      expect(cli.calls.single, ['filesystem', 'info', '/my-files/Invoices', '--json']);
    });

    test('tool missing', () async {
      final cli = FakeCli((_) => ok)..missing = true;
      final s = await ProtonDriveCliUploader(runner: cli).checkStatus('/my-files/X');
      expect(s.state, DriveState.toolMissing);
      expect(s.canUpload, isFalse);
    });
  });

  group('ensureFolder', () {
    test('creates only the missing folders, top down', () async {
      final existing = {'/my-files/Invoices'};
      final cli = FakeCli((args) {
        if (args[1] == 'info') return existing.contains(args[2]) ? ok : notFound;
        if (args[1] == 'create-folder') {
          existing.add('${args[2]}/${args[3]}');
          return ok;
        }
        return const CliOutput(2, '', 'unexpected');
      });
      await ProtonDriveCliUploader(runner: cli).ensureFolder('/my-files/Invoices/Acme/2026-12/');
      expect(cli.calls, [
        ['filesystem', 'info', '/my-files/Invoices', '--json'],
        ['filesystem', 'info', '/my-files/Invoices/Acme', '--json'],
        ['filesystem', 'create-folder', '/my-files/Invoices', 'Acme', '--json'],
        ['filesystem', 'info', '/my-files/Invoices/Acme/2026-12', '--json'],
        ['filesystem', 'create-folder', '/my-files/Invoices/Acme', '2026-12', '--json'],
      ]);
    });

    test('must be under /my-files', () async {
      final cli = FakeCli((_) => ok);
      await expectLater(ProtonDriveCliUploader(runner: cli).ensureFolder('/devices/x'),
          throwsA(isA<UploadException>()));
      expect(cli.calls, isEmpty);
    });

    test('stops when signed out', () async {
      await expectLater(
        ProtonDriveCliUploader(runner: FakeCli((_) => signedOut)).ensureFolder('/my-files/A'),
        throwsA(isA<UploadException>().having((e) => e.state, 'state', DriveState.signedOut)),
      );
    });

    test('create-folder failure is reported', () async {
      final cli = FakeCli((args) => args[1] == 'info'
          ? notFound
          : const CliOutput(1, '', 'Insufficient permissions'));
      await expectLater(
        ProtonDriveCliUploader(runner: cli).ensureFolder('/my-files/A'),
        throwsA(isA<UploadException>()
            .having((e) => e.message, 'message', contains('Insufficient permissions'))),
      );
    });
  });

  group('signIn', () {
    test('runs auth login --json and passes the https sign-in address on', () async {
      final cli = FakeCli((_) => ok)
        ..stdoutLines = ['{"signInUrl":"https://account.proton.me/sign-in?x=1"}'];
      Uri? seen;
      await ProtonDriveCliUploader(runner: cli).signIn(onSignInUrl: (u) => seen = u);
      expect(cli.calls.single, ['auth', 'login', '--json']);
      expect(seen, Uri.parse('https://account.proton.me/sign-in?x=1'));
    });

    test('ignores non-https addresses and noise', () async {
      final cli = FakeCli((_) => ok)
        ..stdoutLines = ['hello', '{"signInUrl":"http://evil.example"}', '{bad json'];
      Uri? seen;
      await ProtonDriveCliUploader(runner: cli).signIn(onSignInUrl: (u) => seen = u);
      expect(seen, isNull);
    });

    test('failure throws', () async {
      final cli = FakeCli((_) => const CliOutput(1, '', 'Authentication cancelled'));
      await expectLater(ProtonDriveCliUploader(runner: cli).signIn(),
          throwsA(isA<UploadException>()));
    });
  });

  group('ProcessCliRunner', () {
    test('runs a real program and streams lines', () async {
      if (Platform.isWindows) return;
      final lines = <String>[];
      final o = await const ProcessCliRunner()
          .run('sh', ['-c', 'echo one; echo two; echo err >&2; exit 3'], onStdoutLine: lines.add);
      expect(o.exitCode, 3);
      expect(lines, ['one', 'two']);
      expect(o.stderr.trim(), 'err');
    });

    test('throws ProcessException for a missing program', () async {
      await expectLater(
        const ProcessCliRunner().run('definitely-not-a-real-program-xyz', []),
        throwsA(isA<ProcessException>()),
      );
    });
  });
}
