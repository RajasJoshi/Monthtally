import 'dart:convert';

import 'uploader.dart';

/// Everything the app knows about the `proton-drive` CLI's command line and
/// output lives here: the arguments it sends and how it reads the answers.
/// When Proton changes the CLI, this is the one file to update (and its
/// tests in test/proton_cli_protocol_test.dart).
///
/// Checked against the CLI source (github.com/ProtonDriveApps/sdk, `cli/`)
/// for releases 0.7.0, 0.8.0 and 0.9.0. 0.9.0 (5 Oct 2026) is the latest
/// release on Proton's download page as of 26 Dec 2026.
///
/// Changes that matter to this app:
/// * 0.8.0 removed `--conflict-strategy` (the flag in the June 2026 blog
///   post); uploads use `--file-conflict-strategy` and
///   `--folder-conflict-strategy`, which exist since 0.7.0.
/// * 0.8.0 added the `version` command; 0.7.0 has none.
/// * Up to 0.8.0 the upload summary's `failures[].error` is an object
///   (usually `{}`); from 0.9.0 it is a text message.
abstract final class ProtonCli {
  /// Oldest release with everything the app uses (`version` command and the
  /// split conflict-strategy flags).
  static const minimumVersion = CliVersion(0, 8, 0);

  /// The release this app was checked against.
  static const testedVersion = CliVersion(0, 9, 0);

  // ---- Arguments ----

  static List<String> versionArgs() => const ['version'];

  static List<String> loginArgs() => const ['auth', 'login', '--json'];

  static List<String> infoArgs(String remotePath) =>
      ['filesystem', 'info', remotePath, '--json'];

  static List<String> createFolderArgs(String parent, String name) =>
      ['filesystem', 'create-folder', parent, name, '--json'];

  static List<String> uploadArgs(
          List<String> localFiles, String remoteFolder, String fileConflictStrategy) =>
      [
        'filesystem',
        'upload',
        '--json',
        '--file-conflict-strategy',
        fileConflictStrategy,
        '--folder-conflict-strategy',
        'merge',
        '--skip-thumbnails',
        ...localFiles,
        remoteFolder,
      ];

  // ---- Reading output ----

  /// `version` prints `Proton Drive CLI cli-drive@0.9.0` (the part before
  /// `@` depends on who built it) and then the SDK version.
  static CliVersion? parseVersion(String stdout) {
    final m = RegExp(r'Proton Drive CLI\s+(?:\S*@)?v?(\d+)\.(\d+)\.(\d+)').firstMatch(stdout);
    if (m == null) return null;
    return CliVersion(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }

  /// `auth login --json` prints `{"signInUrl": "https://..."}` while it
  /// waits. Only https addresses are accepted.
  static Uri? parseSignInUrl(String line) {
    final t = line.trim();
    if (!t.startsWith('{')) return null;
    try {
      final j = jsonDecode(t);
      if (j is Map && j['signInUrl'] is String) {
        final u = Uri.tryParse(j['signInUrl'] as String);
        if (u != null && u.scheme == 'https' && u.host.isNotEmpty) return u;
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  /// `filesystem upload --json` prints one line:
  /// `{"transferredItems","transferredBytes","skippedItems","failedItems",
  /// "failures":[{"name","nodeUid","error"}]}` (it exits 1 when any failed).
  /// Returns null when no such line is found.
  static UploadResult? parseUploadSummary(String stdout) {
    final lines = stdout.split('\n').map((l) => l.trim()).toList().reversed;
    for (final line in lines) {
      if (!line.startsWith('{')) continue;
      final Object? j;
      try {
        j = jsonDecode(line);
      } on FormatException {
        continue;
      }
      if (j is! Map || !j.containsKey('transferredItems')) continue;
      final Map summary = j;
      int n(String k) => (summary[k] as num?)?.toInt() ?? 0;
      final failures = <UploadFailure>[
        for (final f in (summary['failures'] as List? ?? const []))
          if (f is Map) UploadFailure('${f['name'] ?? ''}', _errorText(f['error'])),
      ];
      // failedItems may count failures that aren't listed.
      while (failures.length < n('failedItems')) {
        failures.add(const UploadFailure('', 'Upload failed'));
      }
      return UploadResult(
        uploaded: n('transferredItems'),
        skipped: n('skippedItems'),
        bytes: n('transferredBytes'),
        failures: failures,
      );
    }
    return null;
  }

  /// 0.9.0 sends a message; 0.8.0 and older send an Error object, which
  /// JSON turns into `{}` or `{"name":...,"message":...}`.
  static String _errorText(Object? error) {
    if (error is String && error.trim().isNotEmpty) return error.trim();
    if (error is Map) {
      final msg = error['message'] ?? error['name'];
      if (msg is String && msg.trim().isNotEmpty) return msg.trim();
    }
    return 'Upload failed (the CLI gave no reason)';
  }

  /// The message to show from a failed command: the first line of stderr
  /// (skipping the `=====` banner of a crash), else stdout.
  static String errorText(int exitCode, String stdout, String stderr) {
    final e = stderr.trim();
    if (e.isNotEmpty) {
      return e
          .split('\n')
          .map((l) => l.trim())
          .firstWhere((l) => l.isNotEmpty && !l.startsWith('==='), orElse: () => e);
    }
    final s = stdout.trim();
    return s.isEmpty ? 'proton-drive exited with code $exitCode' : s;
  }

  /// "You need to login first" and similar.
  static bool isSignedOut(String text) {
    final t = text.toLowerCase();
    return t.contains('login first') ||
        t.contains('log in first') ||
        t.contains('not logged in') ||
        t.contains('sign in first');
  }

  /// "Node not found: Invoices", "Path ... not found".
  static bool isNotFound(String text) => text.toLowerCase().contains('not found');

  /// "Command not found: version" from releases without that command.
  static bool isUnknownCommand(String text) =>
      text.toLowerCase().contains('command not found');
}

class CliVersion implements Comparable<CliVersion> {
  const CliVersion(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  @override
  int compareTo(CliVersion other) => major != other.major
      ? major.compareTo(other.major)
      : minor != other.minor
          ? minor.compareTo(other.minor)
          : patch.compareTo(other.patch);

  bool operator <(CliVersion other) => compareTo(other) < 0;
  bool operator >(CliVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) => other is CliVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}
