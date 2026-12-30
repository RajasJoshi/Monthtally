import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../backups.dart';
import 'common.dart';

/// Settings > Backups: where the copies are, the newest ones, and Restore.
class BackupsSection extends StatefulWidget {
  const BackupsSection({super.key, required this.controller});
  final AppController controller;

  @override
  State<BackupsSection> createState() => _BackupsSectionState();
}

class _BackupsSectionState extends State<BackupsSection> {
  bool showAll = false;
  bool busy = false;

  AppController get c => widget.controller;

  void _refresh() => setState(() {});

  static final _when = DateFormat('EEE d MMM yyyy, HH:mm', 'en_US');

  static String _size(int bytes) => bytes < 1024
      ? '$bytes B'
      : '${(bytes / 1024).toStringAsFixed(bytes < 10240 ? 1 : 0)} KB';

  Future<void> _backUpNow() async {
    setState(() => busy = true);
    try {
      final made = await c.backUpNow();
      if (mounted) {
        showMessage(
          context,
          made == null
              ? 'Nothing changed since the newest backup.'
              : 'Backup made.',
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, 'Backup failed: $e', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
      _refresh();
    }
  }

  Future<void> _restore(BackupInfo b) async {
    final ok = await confirm(
      context,
      'Restore the backup from ${_when.format(b.takenAt)}?',
      'Your data goes back to how it was then: clients, hours, invoices and settings. '
          'Your data as it is now is backed up first, so you can go back to it the same way.',
      action: 'Restore',
    );
    if (!ok) return;
    setState(() => busy = true);
    try {
      await c.restoreBackup(b);
      if (mounted) {
        showMessage(context, 'Restored the backup from ${_when.format(b.takenAt)}.');
      }
    } catch (e) {
      if (mounted) {
        showMessage(context, 'Could not restore it: $e', error: true);
      }
    } finally {
      if (mounted) setState(() => busy = false);
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final backups = c.backups;
    if (backups == null) {
      return Text(
        'Backups are off for this data store.',
        style: theme.textTheme.bodySmall,
      );
    }
    List<BackupInfo> all;
    try {
      all = backups.listSync();
    } catch (_) {
      all = const [];
    }
    final shown = showAll ? all : all.take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Each time Monthtally starts, it keeps a dated copy of your data file '
          '(when it changed), on this computer only. The newest ${backups.keep} are kept.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 4),
        SelectableText(backups.folder.path, style: theme.textTheme.bodySmall),
        if (c.backupError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'The backup at start-up failed: ${c.backupError}',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: busy ? null : _backUpNow,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Back up now'),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: () async {
                await backups.folder.create(recursive: true);
                await openWithSystem(backups.folder.path);
              },
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Open folder'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (all.isEmpty)
          Text('No backups yet.', style: theme.textTheme.bodySmall),
        for (final b in shown)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.history),
            title: Text(_when.format(b.takenAt)),
            subtitle: Text(_size(b.bytes)),
            trailing: TextButton(
              onPressed: busy ? null : () => _restore(b),
              child: const Text('Restore'),
            ),
          ),
        if (all.length > 5)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => showAll = !showAll),
              child: Text(showAll ? 'Show fewer' : 'Show all ${all.length}'),
            ),
          ),
      ],
    );
  }
}
