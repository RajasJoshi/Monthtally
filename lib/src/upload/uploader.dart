/// The one interface the app uses to put files in the cloud.
///
/// Today the only implementation is [ProtonDriveCliUploader] (Proton's
/// official `proton-drive` command-line tool). When the Proton Drive SDK
/// allows third-party apps to sign in, an SDK-based class can implement this
/// and nothing else in the app has to change.
abstract interface class DriveUploader {
  /// Shown in the UI, e.g. "Proton Drive".
  String get serviceName;

  /// Is the upload tool installed, and new enough? Cheap enough to run at
  /// start-up; needs no network or sign-in.
  Future<DriveStatus> checkTool();

  /// Is the tool installed, signed in, and does [remoteFolder] exist?
  Future<DriveStatus> checkStatus(String remoteFolder);

  /// Starts sign-in. [onSignInUrl] gets the browser address as soon as it is
  /// known, so the app can show it in case the browser didn't open. Completes
  /// when sign-in has finished.
  Future<void> signIn({void Function(Uri url)? onSignInUrl});

  /// Creates [remoteFolder] and any missing parent folders.
  Future<void> ensureFolder(String remoteFolder);

  /// Uploads [localFiles] into [remoteFolder] (which must exist).
  Future<UploadResult> upload(List<String> localFiles, String remoteFolder);
}

enum DriveState {
  /// Installed, signed in, folder exists.
  ready,

  /// Signed in, but the folder isn't there yet (upload creates it).
  folderMissing,
  signedOut,
  toolMissing,

  /// Installed, but older than the app supports.
  toolTooOld,
  error,
}

class DriveStatus {
  const DriveStatus(this.state, [this.message = '']);
  final DriveState state;
  final String message;

  bool get canUpload =>
      state == DriveState.ready || state == DriveState.folderMissing;

  @override
  String toString() => 'DriveStatus($state, $message)';
}

class UploadFailure {
  const UploadFailure(this.name, this.error);
  final String name;
  final String error;
}

class UploadResult {
  const UploadResult({
    required this.uploaded,
    required this.skipped,
    required this.failures,
    this.bytes = 0,
  });

  final int uploaded;

  /// Files left as they were, e.g. because the same content is already there.
  final int skipped;
  final int bytes;
  final List<UploadFailure> failures;

  bool get ok => failures.isEmpty;
}

class UploadException implements Exception {
  UploadException(this.message, {this.state = DriveState.error});
  final String message;
  final DriveState state;

  @override
  String toString() => message;
}
