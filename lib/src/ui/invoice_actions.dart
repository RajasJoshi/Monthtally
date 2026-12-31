import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../billing.dart';
import '../locking.dart';
import '../models.dart';
import 'common.dart';

/// Issues a draft after saying what locking means. Returns true when issued.
Future<bool> issueInvoice(BuildContext context, AppController c, InvoiceRecord draft) async {
  final client = c.clientById(draft.clientId);
  final period = Period(draft.year, draft.month);
  final totals = client == null
      ? null
      : InvoiceTotals.compute(client, c.entriesFor(draft.clientId, period));
  final ok = await confirm(
    context,
    'Issue ${draft.number}?',
    '${client?.name ?? 'Client'}, ${period.label}: '
        '${totals == null ? '' : '${formatHours(totals.totalHours)} hours, '
            '${formatMoney(totals.total, client!.currency)}'}, '
        'dated ${formatInvoiceDate(draft.issueDate)}.\n\n'
        'Once issued, the invoice is locked: later changes to the client, rate, '
        'your details or the hours don\'t change it, and it is never deleted. '
        'To correct it, you make a credit note and a new invoice.',
    action: 'Issue',
  );
  if (!ok || !context.mounted) return false;
  try {
    final r = await c.issue(draft);
    if (context.mounted) showMessage(context, '${r.number} is issued and locked.');
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, '$e', error: true);
    return false;
  }
}

/// Discards a draft (only the newest number) after confirming.
Future<void> discardDraft(BuildContext context, AppController c, InvoiceRecord draft) async {
  try {
    c.checkCanDiscard(draft);
  } catch (e) {
    showMessage(context, '$e', error: true);
    return;
  }
  final ok = await confirm(
    context,
    'Discard draft ${draft.number}?',
    'The number ${draft.number} goes back to be used by the next invoice. '
        'The draft files move to the superseded folder; nothing is deleted.',
    action: 'Discard',
  );
  if (!ok || !context.mounted) return;
  try {
    await c.discardDraft(draft);
    if (context.mounted) showMessage(context, 'Draft ${draft.number} discarded.');
  } catch (e) {
    if (context.mounted) showMessage(context, '$e', error: true);
  }
}

/// Asks for an optional reason and makes a credit note for [invoice].
Future<void> makeCreditNote(BuildContext context, AppController c, InvoiceRecord invoice) async {
  final reason = await showDialog<String>(
    context: context,
    builder: (_) => CreditNoteDialog(invoice: invoice, next: peekCreditNoteNumber(c.settings,
        c.data.invoices.map((r) => r.number))),
  );
  if (reason == null || !context.mounted) return;
  try {
    final cn = await c.creditNote(invoice, reason: reason);
    if (context.mounted) {
      showMessage(context, '${cn.number} cancels ${invoice.number}. '
          'You can now make a new invoice for ${Period(invoice.year, invoice.month).label}.');
    }
  } catch (e) {
    if (context.mounted) showMessage(context, '$e', error: true);
  }
}

/// Checks an issued record's files against their stored SHA-256 and offers
/// to make missing or changed ones again from the record.
Future<void> checkAndRestoreFiles(
    BuildContext context, AppController c, InvoiceRecord r) async {
  final check = await c.checkFiles(r);
  if (!context.mounted) return;
  String word(FileCheck f) => switch (f) {
        FileCheck.ok => 'as issued',
        FileCheck.changed => 'changed since it was issued',
        FileCheck.missing => 'missing',
        FileCheck.notIssued => 'no stored hash',
      };
  final bad = [check.pdf, check.timesheet]
      .any((f) => f == FileCheck.changed || f == FileCheck.missing);
  if (r.imported) {
    showMessage(
        context,
        check.pdf == FileCheck.ok
            ? 'The PDF of ${r.number} is exactly as imported.'
            : 'The PDF of ${r.number} is ${word(check.pdf)}. It was imported, so Monthtally '
                'can\'t make it again: put the original file back at ${r.invoicePath}.',
        error: check.pdf != FileCheck.ok);
    return;
  }
  if (!bad) {
    showMessage(context, 'The files of ${r.number} are exactly as issued.');
    return;
  }
  final ok = await confirm(
    context,
    'Restore the files of ${r.number}?',
    'PDF: ${word(check.pdf)}.${r.isCreditNote ? '' : '\nTimesheet: ${word(check.timesheet)}.'}'
        '\n\nThe app makes them again from the record of what was issued. A changed '
        'file is moved to the superseded folder first.',
    action: 'Restore',
  );
  if (!ok || !context.mounted) return;
  try {
    final done = await c.restoreFiles(r);
    if (context.mounted) showMessage(context, done.join(' '));
  } catch (e) {
    if (context.mounted) showMessage(context, '$e', error: true);
  }
}

/// Before hours change in a month that an issued invoice already bills, says
/// that the invoice stays as issued. Returns true to go ahead.
Future<bool> confirmInvoicedMonthEdit(
    BuildContext context, AppController c, String clientId, Iterable<DateTime> dates) async {
  final issued = <String, InvoiceRecord>{};
  for (final d in dates) {
    final r = c.issuedInvoiceCovering(clientId, d);
    if (r != null) issued[r.number] = r;
  }
  if (issued.isEmpty) return true;
  final r = issued.values.first;
  final month = Period(r.year, r.month).label;
  return confirm(
    context,
    '$month is already invoiced',
    '${r.number} was issued for $month. Changing these hours doesn\'t change that '
        'invoice. To bill the change, make a credit note for ${r.number} on the '
        'Invoices page, then a new invoice for $month.',
    action: 'Change hours',
  );
}

class CreditNoteDialog extends StatefulWidget {
  const CreditNoteDialog({super.key, required this.invoice, required this.next});
  final InvoiceRecord invoice;
  final String next;

  @override
  State<CreditNoteDialog> createState() => _CreditNoteDialogState();
}

class _CreditNoteDialogState extends State<CreditNoteDialog> {
  final reason = TextEditingController();

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.invoice;
    return AlertDialog(
      title: Text('Credit note for ${r.number}'),
      content: SizedBox(
        width: 440,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${widget.next} cancels ${r.number} in full '
              '(${formatMoney(r.total, r.currency)}). It is issued and locked straight away, '
              'and ${Period(r.year, r.month).label} can then be invoiced again.'),
          const SizedBox(height: 12),
          TextField(
            controller: reason,
            decoration: const InputDecoration(labelText: 'Reason (optional, printed on it)'),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, reason.text.trim()),
          child: Text('Make ${widget.next}'),
        ),
      ],
    );
  }
}
