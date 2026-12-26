import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app_controller.dart';
import '../billing.dart';
import 'common.dart';
import 'upload_flow.dart';

class InvoicesPage extends StatelessWidget {
  const InvoicesPage({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final invoices = controller.invoicesNewestFirst;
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
                final client = controller.clientById(r.clientId)?.name ?? 'Deleted client';
                final status = r.uploadedAt == null
                    ? 'Not uploaded'
                    : 'Uploaded ${formatDate(r.uploadedAt!)} to ${r.uploadedTo}';
                final missing = !File(r.invoicePath).existsSync();
                return ListTile(
                  title: Text('${r.number}  ·  $client'),
                  subtitle: Text(
                      '${Period(r.year, r.month).label}  ·  ${formatMoney(r.total, r.currency)}'
                      '  ·  due ${formatDate(r.dueDate)}  ·  ${missing ? 'Files missing' : status}'),
                  trailing: Wrap(spacing: 4, children: [
                    IconButton(
                      tooltip: 'Open PDF',
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      onPressed: missing ? null : () => openWithSystem(r.invoicePath),
                    ),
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
                    IconButton(
                      tooltip: 'Upload to Proton Drive',
                      icon: const Icon(Icons.cloud_upload_outlined),
                      onPressed: missing ? null : () => runUpload(context, controller, r),
                    ),
                  ]),
                );
              },
            ),
    );
  }
}
