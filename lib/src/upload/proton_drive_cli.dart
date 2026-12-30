import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'proton_cli_protocol.dart';
import 'uploader.dart';

/// What a finished command printed.
class CliOutput {
  const CliOutput(this.exitCode, this.stdout, this.stderr);
  final int exitCode;
  final String stdout;
  final String stderr;
}

/// Runs the CLI. Swapped for a fake in tests.
abstract interface class CliRunner {
  /// Runs `<executable> <args>`. [onStdoutLine] sees each stdout line as it
  /// arrives. Throws [ProcessException] when the program can't be started.
  Future<CliOutput> run(
    String executable,
    List<String> args, {
    void Function(String line)? onStdoutLine,
    Duration? timeout,
  });
}

class ProcessCliRunner implements CliRunner {
  const ProcessCliRunner();

  @override
  Future<CliOutput> run(
    String executable,
    List<String> args, {
    void Function(String line)? onStdoutLine,
    Duration? timeout,
  }) async {
    final process = await Process.start(executable, args);
    // The CLI's interactive prompts are off with --json; close stdin so a
    // prompt can never hang the app.
    unawaited(process.stdin.close());
    final out = StringBuffer();
    final err = StringBuffer();
    final outDone = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      out.writeln(line);
      onStdoutLine?.call(line);
    }).asFuture<void>();
    final errDone =
        process.stderr.transform(utf8.decoder).listen(err.write).asFuture<void>();
    Future<int> exit = process.exitCode;
    if (timeout != null) {
      exit = exit.timeout(timeout, onTimeout: () {
        process.kill();
        throw TimeoutException('proton-drive did not finish in time', timeout);
      });
    }
    final code = await exit;
    await Future.wait([outDone, errDone]);
    return CliOutput(code, out.toString(), err.toString());
  }
}

/// Uploads with Proton's official `proton-drive` CLI. The commands it sends
/// and how it reads the answers are all in [ProtonCli]
/// (proton_cli_protocol.dart); this class only runs them.
class ProtonDriveCliUploader implements DriveUploader {
  ProtonDriveCliUploader({
    this.executable = 'proton-drive',
    this.fileConflictStrategy = 'create-new-revision',
    CliRunner? runner,
    this.timeout = const Duration(minutes: 10),
    this.signInTimeout = const Duration(minutes: 10),
  }) : runner = runner ?? const ProcessCliRunner();

  final String executable;
  final String fileConflictStrategy;
  final CliRunner runner;
  final Duration timeout;
  final Duration signInTimeout;

  @override
  String get serviceName => 'Proton Drive';

  static const _download = 'https://proton.me/download/drive/cli/index.html';

  Future<CliOutput> _run(List<String> args,
      {void Function(String)? onLine, Duration? timeout}) async {
    try {
      return await runner.run(executable, args,
          onStdoutLine: onLine, timeout: timeout ?? this.timeout);
    } on ProcessException catch (e) {
      throw UploadException(
        'Could not start "$executable" (${e.message}). Install Proton\'s '
        'proton-drive CLI from $_download, or set its full path in Settings.',
        state: DriveState.toolMissing,
      );
    } on TimeoutException {
      throw UploadException('proton-drive did not finish in time.');
    }
  }

  String _error(CliOutput o) => ProtonCli.errorText(o.exitCode, o.stdout, o.stderr);

  /// The installed CLI's version, or null when it doesn't say.
  Future<CliVersion?> version() async {
    // `version` also looks online for a newer release (5 s limit), so give
    // it some room.
    final o = await _run(ProtonCli.versionArgs(), timeout: const Duration(seconds: 30));
    final v = ProtonCli.parseVersion(o.stdout);
    if (v != null) return v;
    if (o.exitCode != 0 && ProtonCli.isUnknownCommand(_error(o))) {
      // Releases before 0.8.0 have no `version` command.
      return const CliVersion(0, 0, 0);
    }
    return null;
  }

  @override
  Future<DriveStatus> checkTool() async {
    final CliVersion? v;
    try {
      v = await version();
    } on UploadException catch (e) {
      return DriveStatus(e.state, e.message);
    }
    if (v == null) {
      return const DriveStatus(DriveState.ready,
          'proton-drive is installed, but its version could not be read.');
    }
    if (v < ProtonCli.minimumVersion) {
      final have = v == const CliVersion(0, 0, 0) ? 'an older release' : v.toString();
      return DriveStatus(
        DriveState.toolTooOld,
        'proton-drive $have is too old; this app needs ${ProtonCli.minimumVersion} '
        'or newer. Download the latest from $_download.',
      );
    }
    final note = v > ProtonCli.testedVersion
        ? ' (newer than ${ProtonCli.testedVersion}, which this app was checked against)'
        : '';
    return DriveStatus(DriveState.ready, 'proton-drive $v$note');
  }

  @override
  Future<DriveStatus> checkStatus(String remoteFolder) async {
    final CliOutput o;
    try {
      o = await _run(ProtonCli.infoArgs(remoteFolder), timeout: const Duration(minutes: 2));
    } on UploadException catch (e) {
      return DriveStatus(e.state, e.message);
    }
    if (o.exitCode == 0) return const DriveStatus(DriveState.ready);
    final text = _error(o);
    if (ProtonCli.isSignedOut(text)) {
      return const DriveStatus(DriveState.signedOut, 'Not signed in to Proton Drive.');
    }
    if (ProtonCli.isNotFound(text)) {
      return DriveStatus(DriveState.folderMissing,
          '$remoteFolder does not exist yet. It will be created on upload.');
    }
    return DriveStatus(DriveState.error, text);
  }

  @override
  Future<void> signIn({void Function(Uri url)? onSignInUrl}) async {
    final o = await _run(ProtonCli.loginArgs(), timeout: signInTimeout, onLine: (line) {
      final url = ProtonCli.parseSignInUrl(line);
      if (url != null) onSignInUrl?.call(url);
    });
    if (o.exitCode != 0) {
      throw UploadException('Sign-in did not finish: ${_error(o)}',
          state: DriveState.signedOut);
    }
  }

  /// `/my-files/a/b` -> `['my-files', 'a', 'b']`
  static List<String> splitRemote(String path) =>
      path.split('/').where((s) => s.isNotEmpty).toList();

  @override
  Future<void> ensureFolder(String remoteFolder) async {
    final parts = splitRemote(remoteFolder);
    if (parts.isEmpty || parts.first != 'my-files') {
      throw UploadException(
          'The Proton Drive folder must start with /my-files, '
          'for example /my-files/Invoices.',
          permanent: true);
    }
    for (var i = 1; i < parts.length; i++) {
      final parent = '/${parts.sublist(0, i).join('/')}';
      final here = '$parent/${parts[i]}';
      final info = await _run(ProtonCli.infoArgs(here));
      if (info.exitCode == 0) continue;
      final text = _error(info);
      if (ProtonCli.isSignedOut(text)) {
        throw UploadException('Not signed in to Proton Drive.', state: DriveState.signedOut);
      }
      if (!ProtonCli.isNotFound(text)) throw UploadException(text);
      final made = await _run(ProtonCli.createFolderArgs(parent, parts[i]));
      if (made.exitCode != 0) {
        throw UploadException('Could not create $here: ${_error(made)}');
      }
    }
  }

  @override
  Future<UploadResult> upload(List<String> localFiles, String remoteFolder) async {
    if (localFiles.isEmpty) {
      return const UploadResult(uploaded: 0, skipped: 0, failures: []);
    }
    final o = await _run(ProtonCli.uploadArgs(localFiles, remoteFolder, fileConflictStrategy));
    final summary = ProtonCli.parseUploadSummary(o.stdout);
    if (summary != null) return summary;
    final text = _error(o);
    final signedOut = ProtonCli.isSignedOut(text);
    throw UploadException(signedOut ? 'Not signed in to Proton Drive.' : text,
        state: signedOut ? DriveState.signedOut : DriveState.error);
  }
}
