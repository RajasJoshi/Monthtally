import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// Opens a file or folder with the system's default app.
Future<void> openWithSystem(String path) async {
  if (Platform.isLinux) {
    await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
  } else if (Platform.isMacOS) {
    await Process.start('open', [path], mode: ProcessStartMode.detached);
  } else if (Platform.isWindows) {
    await Process.start('explorer', [path], mode: ProcessStartMode.detached);
  }
}

void showMessage(BuildContext context, String text, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(SnackBar(
    content: Text(text),
    backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    duration: Duration(seconds: error ? 8 : 4),
  ));
}

Future<bool> confirm(BuildContext context, String title, String body,
    {String action = 'Delete'}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
      ],
    ),
  );
  return ok ?? false;
}

/// Parses "7.5" or "7,5". Returns null for anything else.
double? parseNumber(String s) => double.tryParse(s.trim().replaceAll(',', '.'));

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );
}
