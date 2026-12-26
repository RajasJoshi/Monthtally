import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/upload/proton_cli_protocol.dart';

void main() {
  group('arguments', () {
    test('upload uses the split conflict-strategy flags (0.8.0+)', () {
      final args = ProtonCli.uploadArgs(['/a.xlsx', '/b.pdf'], '/my-files/X', 'skip');
      expect(args, [
        'filesystem', 'upload', '--json',
        '--file-conflict-strategy', 'skip',
        '--folder-conflict-strategy', 'merge',
        '--skip-thumbnails',
        '/a.xlsx', '/b.pdf', '/my-files/X',
      ]);
      expect(args, isNot(contains('--conflict-strategy')),
          reason: 'removed in CLI 0.8.0; the June 2026 blog still shows it');
    });

    test('other commands', () {
      expect(ProtonCli.versionArgs(), ['version']);
      expect(ProtonCli.loginArgs(), ['auth', 'login', '--json']);
      expect(ProtonCli.infoArgs('/my-files/A'), ['filesystem', 'info', '/my-files/A', '--json']);
      expect(ProtonCli.createFolderArgs('/my-files', 'A'),
          ['filesystem', 'create-folder', '/my-files', 'A', '--json']);
    });
  });

  group('parseVersion', () {
    test('official and self-built releases', () {
      expect(ProtonCli.parseVersion('Proton Drive CLI cli-drive@0.9.0\nProton Drive SDK 0.31.0\n'),
          const CliVersion(0, 9, 0));
      expect(ProtonCli.parseVersion('Proton Drive CLI external-drive-sdkclijs@0.8.2'),
          const CliVersion(0, 8, 2));
      expect(ProtonCli.parseVersion('Proton Drive CLI cli-drive-arch@1.2.3-beta'),
          const CliVersion(1, 2, 3));
    });

    test('nothing to read', () {
      expect(ProtonCli.parseVersion(''), isNull);
      expect(ProtonCli.parseVersion('Proton Drive CLI dev'), isNull);
    });

    test('versions compare', () {
      expect(const CliVersion(0, 7, 9) < ProtonCli.minimumVersion, isTrue);
      expect(const CliVersion(0, 8, 0) < ProtonCli.minimumVersion, isFalse);
      expect(const CliVersion(1, 0, 0) > ProtonCli.testedVersion, isTrue);
      expect(const CliVersion(0, 10, 0) > const CliVersion(0, 9, 12), isTrue);
    });
  });

  group('parseUploadSummary', () {
    String line(Object? failures, {int failed = 0}) => jsonEncode({
          'transferredItems': 1,
          'transferredBytes': 2048,
          'skippedItems': 1,
          'failedItems': failed,
          'failures': failures,
        });

    test('0.9.0: failure errors are text', () {
      final r = ProtonCli.parseUploadSummary(
          'Uploading...\n${line([{'name': 'b.pdf', 'nodeUid': 'x', 'error': 'ValidationError: quota'}], failed: 1)}\n')!;
      expect([r.uploaded, r.skipped, r.bytes], [1, 1, 2048]);
      expect(r.failures.single.name, 'b.pdf');
      expect(r.failures.single.error, 'ValidationError: quota');
    });

    test('0.8.0: failure errors are objects, often empty', () {
      final r = ProtonCli.parseUploadSummary(line([
        {'name': 'a.xlsx', 'error': {}},
        {'name': 'b.pdf', 'error': {'name': 'ValidationError', 'message': 'quota'}},
      ], failed: 2))!;
      expect(r.failures.map((f) => f.error),
          ['Upload failed (the CLI gave no reason)', 'quota']);
    });

    test('unlisted failures still count', () {
      final r = ProtonCli.parseUploadSummary(line([], failed: 2))!;
      expect(r.failures, hasLength(2));
      expect(r.ok, isFalse);
    });

    test('no summary line', () {
      expect(ProtonCli.parseUploadSummary('You need to login first'), isNull);
      expect(ProtonCli.parseUploadSummary('{"other":1}\n{broken'), isNull);
    });
  });

  group('sign-in address', () {
    test('only https', () {
      expect(ProtonCli.parseSignInUrl('{"signInUrl":"https://account.proton.me/x"}'),
          Uri.parse('https://account.proton.me/x'));
      expect(ProtonCli.parseSignInUrl('{"signInUrl":"http://example.com"}'), isNull);
      expect(ProtonCli.parseSignInUrl('{"signInUrl":"https://"}'), isNull);
      expect(ProtonCli.parseSignInUrl('Sign in in your browser.'), isNull);
    });
  });

  group('error text', () {
    test('first useful stderr line, else stdout, else exit code', () {
      expect(ProtonCli.errorText(1, '', '====\nError: boom\n  at x'), 'Error: boom');
      expect(ProtonCli.errorText(1, 'out', ''), 'out');
      expect(ProtonCli.errorText(3, '', ''), 'proton-drive exited with code 3');
    });

    test('kinds of error', () {
      expect(ProtonCli.isSignedOut('You need to login first'), isTrue);
      expect(ProtonCli.isNotFound('Node not found: Invoices'), isTrue);
      expect(ProtonCli.isUnknownCommand('Command not found: version '), isTrue);
      expect(ProtonCli.isSignedOut('Node not found'), isFalse);
    });
  });
}
