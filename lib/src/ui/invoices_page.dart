import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app_controller.dart';
import '../billing.dart';
import '../models.dart';
import 'common.dart';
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
    final issued = 'Issued ${formatDate(r.issueDate)}${r.migrated ? ' (before locking)' : ''}';
    if (r.creditedBy.isNotEmpty) return '$issued, cancelled by ${r.creditedBy}';
    return '$issued, locked, $upload';
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final invoices = c.invoicesNewestFirst;
    return Scaffold(
      appBar: AppBar(title: const Text('Invoices')),
      body: invoices.isEmpty
          ? const Center(
              child: Text('No invoices yet. Make one from the Timesheet page.'))
          : ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: invoices.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final r = invoices[i];
                final missing = !File(r.invoicePath).existsSync();
                final amount = r.isCreditNote
                    ? '−${formatMoney(r.total, r.currency)}'
                    : formatMoney(r.total, r.currency);
                return ListTile(
                  leading: Icon(r.isDraft
                      ? Icons.edit_note
                      : r.isCreditNote
                          ? Icons.undo
                          : Icons.lock_outline),
                  title: Text('${r.number}  ·  ${c.clientNameOf(r)}'),
                  subtitle: Text(
                      '${Period(r.year, r.month).label}  ·  $amount'
                      '${r.isCreditNote ? '' : '  ·  due ${formatDate(r.dueDate)}'}'
                      '  ·  ${missing ? 'Files missing' : _status(r)}'),
                  trailing: Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    IconButton(
                      tooltip: 'Open PDF',
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      onPressed: missing ? null : () => openWithSystem(r.invoicePath),
                    ),
                    if (!r.isCreditNote)
                      IconButton(
                        tooltip: 'Open Excel timesheet',
                        icon: const Icon(Icons.table_chart_outlined),
                        onPressed: missing ? null : () => openWithSystem(r.timesheetPath),
                      ),
                    IconButton(
                      tooltip: 'Open folder',
                      icon: const Icon(Icons.folder_open),
                      onPressed: () => openWithSystem(p.dirname(r.invoicePath)),
                    ),
                    if (r.isDraft)
                      FilledButton.icon(
                        onPressed: () => issueInvoice(context, c, r),
                        icon: const Icon(Icons.lock_outline),
                        label: const Text('Issue'),
                      )
                    else
                      IconButton(
                        tooltip: 'Upload to Proton Drive',
                        icon: const Icon(Icons.cloud_upload_outlined),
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
                        if (r.isIssued && !r.isCreditNote && r.creditedBy.isEmpty)
                          const PopupMenuItem(
                              value: 'credit', child: Text('Make a credit note…')),
                        if (r.isIssued)
                          const PopupMenuItem(
                              value: 'check', child: Text('Check and restore files')),
                      ],
                    ),
                  ]),
                );
              },
            ),
    );
  }
}
