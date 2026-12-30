import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../models.dart';
import '../upload/uploader.dart';
import 'common.dart';

/// Uploads one invoice's files, with a progress dialog that shows any
/// automatic retries. Offers sign-in when the CLI says it isn't signed in,
/// and Retry when the upload still fails. Retrying sends the same files
/// again; nothing is made again.
Future<void> runUpload(
    BuildContext context, AppController controller, InvoiceRecord record) async {
  final service = controller.uploader.serviceName;
  final status = ValueNotifier<String>('Uploading ${record.number} to $service…');
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      content: Row(children: [
        const SizedBox(width: 24, height: 24, child: CircularProgressIndicator()),
        const SizedBox(width: 20),
        Expanded(
          child: ValueListenableBuilder<String>(
            valueListenable: status,
            builder: (_, text, _) => Text(text),
          ),
        ),
      ]),
    ),
  );
  void closeProgress() {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }

  String? failed;
  try {
    final result = await controller.upload(record, onStatus: (m) => status.value = m);
    closeProgress();
    if (!context.mounted) return;
    if (result.ok) {
      final skipped = result.skipped > 0
          ? ' ${result.skipped} file(s) were already there unchanged.'
          : '';
      showMessage(context, 'Uploaded to ${record.uploadedTo}.$skipped');
      return;
    }
    failed = result.failures
        .map((f) => f.name.isEmpty ? f.error : '${f.name}: ${f.error}')
        .join('\n');
  } on UploadException catch (e) {
    closeProgress();
    if (!context.mounted) return;
    if (e.state == DriveState.signedOut) {
      final signedIn = await showSignInDialog(context, controller.uploader);
      if (signedIn && context.mounted) {
        await runUpload(context, controller, record);
      }
      return;
    }
    failed = e.message;
  } catch (e) {
    closeProgress();
    failed = '$e';
  } finally {
    status.dispose();
  }
  if (!context.mounted) return;
  final again = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.cloud_off_outlined),
      title: Text('${record.number} didn\'t upload'),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(failed!),
          const SizedBox(height: 12),
          const Text('Your files are kept as they are. Retry sends the same files again; '
              'nothing is made again.'),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Later')),
        FilledButton.icon(
          onPressed: () => Navigator.pop(ctx, true),
          icon: const Icon(Icons.refresh),
          label: const Text('Retry upload'),
        ),
      ],
    ),
  );
  if (again == true && context.mounted) await runUpload(context, controller, record);
}

/// Returns true once sign-in finished.
Future<bool> showSignInDialog(BuildContext context, DriveUploader uploader) async {
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => SignInDialog(uploader: uploader),
  );
  return ok ?? false;
}

class SignInDialog extends StatefulWidget {
  const SignInDialog({super.key, required this.uploader});
  final DriveUploader uploader;

  @override
  State<SignInDialog> createState() => _SignInDialogState();
}

class _SignInDialogState extends State<SignInDialog> {
  Uri? url;
  String? error;
  bool running = false;

  Future<void> _start() async {
    setState(() {
      running = true;
      error = null;
      url = null;
    });
    try {
      await widget.uploader.signIn(onSignInUrl: (u) {
        if (mounted) setState(() => url = u);
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          running = false;
          error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.uploader.serviceName;
    return AlertDialog(
      title: Text('Sign in to $service'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!running && error == null)
              Text('Your browser opens $service\'s own sign-in page. '
                  'The app never sees your password; the session is kept in '
                  'your system keychain.'),
            if (running) ...[
              const Row(children: [
                SizedBox(width: 20, height: 20, child: CircularProgressIndicator()),
                SizedBox(width: 14),
                Expanded(child: Text('Waiting for you to finish signing in in the browser…')),
              ]),
              if (url != null) ...[
                const SizedBox(height: 14),
                const Text('If the browser didn\'t open, open this address:'),
                const SizedBox(height: 6),
                SelectableText(url.toString()),
                TextButton.icon(
                  onPressed: () => Clipboard.setData(ClipboardData(text: url.toString())),
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Copy address'),
                ),
              ],
            ],
            if (error != null)
              Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(running ? 'Close' : 'Cancel'),
        ),
        if (!running)
          FilledButton(
              onPressed: _start, child: Text(error == null ? 'Sign in' : 'Try again')),
      ],
    );
  }
}
