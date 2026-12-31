import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app_controller.dart';
import '../billing.dart';
import '../models.dart';
import 'common.dart';
import 'import_dialog.dart';
import 'invoice_actions.dart';
import 'upload_flow.dart';

class InvoicesPage extends StatelessWidget {
  const InvoicesPage({super.key, required this.controller});
  final AppController controller;

  String _status(InvoiceRecord r) {
    final upload = r.uploadedAt == null
        ? 'not uploaded'
        : 'uploaded ${formatDate(r.uploadedAt!)} to ${r.uploadedTo}';
    if (r.isDraft) return 'Draft, not issued';
    if (r.isCreditNote) return 'Credit note for ${r.creditFor}, $upload';
    if (r.imported) {
      return 'Imported from ${r.importedFrom}, issued ${formatDate(r.issueDate)}, locked, $upload';
    }
    final issued = 'Issued ${formatDate(r.issueDate)}${r.migrated ? ' (before locking)' : ''}';
    if (r.creditedBy.isNotEmpty) return '$issued, cancelled by ${r.creditedBy}';
    return '$issued, locked, $upload';
  }

  Widget _chip(InvoiceRecord r, bool missing) {
    if (r.uploadedAt == null && controller.uploadErrors.containsKey(r.number)) {
      return const StatusChip('Upload failed', tone: StatusTone.warning, icon: Icons.cloud_off_outlined);
    }
    if (missing) return const StatusChip('Files missing', tone: StatusTone.muted, icon: Icons.error_outline);
    if (r.isDraft) return const StatusChip('Draft', tone: StatusTone.warning, icon: Icons.edit_note);
    if (r.isCreditNote) return const StatusChip('Credit note', tone: StatusTone.neutral, icon: Icons.undo);
    if (r.creditedBy.isNotEmpty) {
      return const StatusChip('Cancelled', tone: StatusTone.muted, icon: Icons.block);
    }
    if (r.imported && r.uploadedAt == null) {
      return const StatusChip('Imported', tone: StatusTone.neutral, icon: Icons.history);
    }
    if (r.uploadedAt != null) {
      return const StatusChip('Uploaded', tone: StatusTone.success, icon: Icons.cloud_done_outlined);
    }
    return const StatusChip('Issued', tone: StatusTone.info, icon: Icons.lock_outline);
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final invoices = c.invoicesNewestFirst;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Invoices'), actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: OutlinedButton.icon(
            onPressed: () => pickAndImport(context, c),
            icon: const Icon(Icons.file_download_outlined),
            label: const Text('Import old files'),
          ),
        ),
      ]),
      body: invoices.isEmpty
          ? const EmptyState(
              icon: Icons.receipt_long_outlined,
              message: 'No invoices yet. Make one from the Timesheet page, or import '
                  'your old timesheets and invoices.')
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: invoices.length,
              itemBuilder: (context, i) {
                final r = invoices[i];
                final missing = !File(r.invoicePath).existsSync();
                final amount = r.isCreditNote
                    ? '−${formatMoney(r.total, r.currency)}'
                    : formatMoney(r.total, r.currency);
                return PageBody(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                        child: Row(children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer.withValues(alpha: r.isDraft ? 0.4 : 0.8),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                                r.isDraft
                                    ? Icons.edit_note
                                    : r.isCreditNote
                                        ? Icons.undo
                                        : Icons.receipt_long_outlined,
                                color: scheme.onPrimaryContainer),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Text(r.number,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700)),
                                const SizedBox(width: 10),
                                _chip(r, missing),
                              ]),
                              const SizedBox(height: 2),
                              Text(
                                '${c.clientNameOf(r)}  ·  ${Period(r.year, r.month).label}'
                                '${r.isCreditNote ? '' : '  ·  due ${formatDate(r.dueDate)}'}',
                                style: theme.textTheme.bodyMedium,
                              ),
                              Text(missing ? 'Files missing' : _status(r),
                                  style: theme.textTheme.bodySmall
                                      ?.copyWith(color: scheme.onSurfaceVariant)),
                              if (c.uploadErrors[r.number] case final why?)
                                Text('Upload failed: $why',
                                    style: theme.textTheme.bodySmall
                                        ?.copyWith(color: scheme.error)),
                            ]),
                          ),
                          Text(amount,
                              style: theme.textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(width: 12),
                          IconButton(
                            tooltip: 'Open PDF',
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            onPressed: missing ? null : () => openWithSystem(r.invoicePath),
                          ),
                          if (!r.isCreditNote && r.timesheetPath.isNotEmpty)
                            IconButton(
                              tooltip: 'Open Excel timesheet',
                              icon: const Icon(Icons.table_chart_outlined),
                              onPressed: missing ? null : () => openWithSystem(r.timesheetPath),
                            ),
                          IconButton(
                            tooltip: 'Open folder',
                            icon: const Icon(Icons.folder_open_outlined),
                            onPressed: () => openWithSystem(p.dirname(r.invoicePath)),
                          ),
                          if (r.isDraft)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: FilledButton.icon(
                                onPressed: () => issueInvoice(context, c, r),
                                icon: const Icon(Icons.lock_outline),
                                label: const Text('Issue'),
                              ),
                            )
                          else
                            IconButton(
                              tooltip: c.uploadErrors.containsKey(r.number)
                                  ? 'Retry upload'
                                  : 'Upload to Proton Drive',
                              icon: Icon(c.uploadErrors.containsKey(r.number)
                                  ? Icons.refresh
                                  : Icons.cloud_upload_outlined),
                              onPressed: missing ? null : () => runUpload(context, c, r),
                            ),
                          PopupMenuButton<String>(
                            tooltip: 'More',
                            onSelected: (v) => switch (v) {
                              'discard' => discardDraft(context, c, r),
                              'credit' => makeCreditNote(context, c, r),
                              'check' => checkAndRestoreFiles(context, c, r),
                              _ => null,
                            },
                            itemBuilder: (_) => [
                              if (r.isDraft)
                                const PopupMenuItem(value: 'discard', child: Text('Discard draft')),
                              if (r.isIssued && !r.isCreditNote && !r.imported && r.creditedBy.isEmpty)
                                const PopupMenuItem(
                                    value: 'credit', child: Text('Make a credit note…')),
                              if (r.isIssued)
                                PopupMenuItem(
                                    value: 'check',
                                    child: Text(r.imported ? 'Check file' : 'Check and restore files')),
                            ],
                          ),
                        ]),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
