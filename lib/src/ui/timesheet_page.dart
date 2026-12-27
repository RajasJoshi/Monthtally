import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app_controller.dart';
import '../billing.dart';
import '../models.dart';
import 'common.dart';
import 'invoice_actions.dart';
import 'upload_flow.dart';

/// Next Monday to Friday after [d].
DateTime nextWorkingDay(DateTime d) {
  var n = dateOnly(d).add(const Duration(days: 1));
  while (n.weekday >= DateTime.saturday) {
    n = n.add(const Duration(days: 1));
  }
  return n;
}

class TimesheetPage extends StatefulWidget {
  const TimesheetPage({super.key, required this.controller, required this.onAddClient});
  final AppController controller;
  final VoidCallback onAddClient;

  @override
  State<TimesheetPage> createState() => _TimesheetPageState();
}

class _TimesheetPageState extends State<TimesheetPage> {
  String? clientId;
  late Period period;
  bool busy = false;

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    // Invoices go out for the month that just ended, so start there early in
    // a month; otherwise show the current month.
    final now = c.clock();
    period = now.day <= 7 ? Period.of(now).previous : Period.of(now);
  }

  Client? get client {
    final clients = c.clients;
    if (clients.isEmpty) return null;
    final picked = clientId == null ? null : c.clientById(clientId!);
    return picked != null && !picked.archived ? picked : clients.first;
  }

  TimeEntry? _lastEntry(String clientId) {
    TimeEntry? last;
    for (final e in c.data.entries) {
      if (e.clientId == clientId && (last == null || !e.date.isBefore(last.date))) last = e;
    }
    return last;
  }

  Future<void> _editEntry(Client client,
      {TimeEntry? entry, TimeEntry? template, DateTime? date}) async {
    final saved = await showDialog<TimeEntry>(
      context: context,
      builder: (_) => EntryDialog(
        client: client,
        activities: c.settings.activities,
        people: _peopleFor(entry ?? template),
        yourName: c.settings.userNameForTimesheet,
        period: period,
        entry: entry,
        template: template ?? _lastEntry(client.id),
        initialDate: date,
        today: c.clock(),
      ),
    );
    if (saved != null) {
      if (!mounted) return;
      final dates = [saved.date, if (entry != null) entry.date];
      if (!await confirmInvoicedMonthEdit(context, c, client.id, dates)) return;
      await c.saveEntry(saved);
      if (!period.contains(saved.date)) setState(() => period = Period.of(saved.date));
    }
  }

  /// People to pick from: everyone not archived, plus the person on [e]
  /// if they are archived.
  List<Person> _peopleFor(TimeEntry? e) {
    final list = c.people;
    final x = e == null || e.personId.isEmpty ? null : c.settings.personById(e.personId);
    return [...list, if (x != null && !list.contains(x)) x];
  }

  Future<void> _fillWeekdays(Client client) async {
    final r = await showDialog<FillWeekdaysResult>(
      context: context,
      builder: (_) => FillWeekdaysDialog(
        period: period,
        projects: client.projects,
        activities: c.settings.activities,
        people: c.people,
        yourName: c.settings.userNameForTimesheet,
        template: _lastEntry(client.id),
      ),
    );
    if (r == null || !mounted) return;
    if (!await confirmInvoicedMonthEdit(context, c, client.id, [period.first])) return;
    final added = await c.fillWeekdays(client.id, period, r.hours, r.comment,
        project: r.project, activity: r.activity, personId: r.personId);
    if (mounted) showMessage(context, 'Added $added day(s).');
  }

  Future<void> _generate(Client client) async {
    final preview = c.previewInvoice(client.id, period);
    final issue = await showDialog<DateTime>(
      context: context,
      builder: (_) => MakeInvoiceDialog(
        number: preview.number,
        issueDate: preview.issue,
        termsDays: c.settings.paymentTermsDays,
        remake: c.invoiceFor(client.id, period) != null,
      ),
    );
    if (issue == null) return;
    setState(() => busy = true);
    try {
      final r = await c.generate(client.id, period, issueDate: issue);
      if (mounted) {
        showMessage(context,
            'Made draft ${p.basename(r.timesheetPath)} and ${p.basename(r.invoicePath)}. '
            'Check them, then issue ${r.number}.');
      }
    } catch (e) {
      if (mounted) showMessage(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cl = client;
    if (cl == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Timesheet')),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Add a client first: who you bill, the hourly rate and currency.'),
            const SizedBox(height: 12),
            FilledButton(onPressed: widget.onAddClient, child: const Text('Add a client')),
          ]),
        ),
      );
    }

    final entries = c.entriesFor(cl.id, period);
    final totals = InvoiceTotals.compute(cl, entries);
    final invoice = c.invoiceFor(cl.id, period);
    final changed = invoice == null ? null : c.hoursChangedSinceIssue(invoice);
    final dayFmt = DateFormat('EEE d MMM', 'en_US');

    return Scaffold(
      appBar: AppBar(
        title: const Text('Timesheet'),
        actions: [
          TextButton.icon(
            onPressed: () => _fillWeekdays(cl),
            icon: const Icon(Icons.date_range),
            label: const Text('Fill weekdays'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: () => _editEntry(cl),
            icon: const Icon(Icons.add),
            label: const Text('Add hours'),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(children: [
            SizedBox(
              width: 280,
              child: DropdownButtonFormField<String>(
                key: ValueKey(cl.id),
                initialValue: cl.id,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Bill to'),
                items: [
                  for (final x in c.clients) DropdownMenuItem(value: x.id, child: Text(x.name)),
                ],
                onChanged: (v) => setState(() => clientId = v),
              ),
            ),
            const SizedBox(width: 24),
            IconButton(
                tooltip: 'Previous month',
                onPressed: () => setState(() => period = period.previous),
                icon: const Icon(Icons.chevron_left)),
            SizedBox(
              width: 150,
              child: Text(period.label,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            IconButton(
                tooltip: 'Next month',
                onPressed: () => setState(() => period = period.next),
                icon: const Icon(Icons.chevron_right)),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: entries.isEmpty
              ? Center(child: Text('No hours for ${cl.name} in ${period.label} yet.'))
              : ListView.separated(
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final e = entries[i];
                    final tags = [
                      if (c.settings.people.isNotEmpty) c.settings.nameOf(e.personId),
                      e.project,
                      e.activity,
                    ].where((s) => s.isNotEmpty).join(' · ');
                    return ListTile(
                      dense: true,
                      leading: SizedBox(width: 90, child: Text(dayFmt.format(e.date))),
                      title: Text(e.description.isEmpty ? '(no comment)' : e.description),
                      subtitle: tags.isEmpty ? null : Text(tags),
                      onTap: () => _editEntry(cl, entry: e),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text('${formatHours(e.hours)} h'),
                        IconButton(
                          tooltip: 'Copy to another day',
                          icon: const Icon(Icons.copy_outlined, size: 20),
                          onPressed: () =>
                              _editEntry(cl, template: e, date: nextWorkingDay(e.date)),
                        ),
                        IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: () async {
                            if (await confirmInvoicedMonthEdit(context, c, cl.id, [e.date])) {
                              await c.deleteEntry(e.id);
                            }
                          },
                        ),
                      ]),
                    );
                  },
                ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  totals.mixedRates
                      ? '${formatHours(totals.totalHours)} hours = '
                          '${formatMoney(totals.total, cl.currency)}'
                          '${totals.hasTax ? ' incl. ${totals.taxLabel}' : ''}'
                      : '${formatHours(totals.totalHours)} hours × '
                          '${formatMoney(totals.rate, cl.currency)} = '
                          '${formatMoney(totals.total, cl.currency)}'
                          '${totals.hasTax ? ' incl. ${totals.taxLabel}' : ''}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (totals.byPerson.length > 1)
                  Text(totals.byPerson
                      .map((x) => '${c.settings.nameOf(x.personId)} ${formatHours(x.hours)} h × '
                          '${formatMoney(x.rate, cl.currency)}')
                      .join(', ')),
                const SizedBox(height: 4),
                Text(_invoiceLine(cl, invoice)),
                if (changed != null)
                  Text(
                    'Hours changed since ${invoice!.number} was issued: '
                    '${formatHours(changed.issued)} h on the invoice, ${formatHours(changed.now)} h now. '
                    'To bill the change, make a credit note on the Invoices page, then a new invoice.',
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
              ]),
            ),
            if (invoice != null) ...[
              TextButton.icon(
                onPressed: () => openWithSystem(p.dirname(invoice.invoicePath)),
                icon: const Icon(Icons.folder_open),
                label: const Text('Open folder'),
              ),
              const SizedBox(width: 8),
            ],
            if (invoice != null && invoice.isIssued)
              FilledButton.icon(
                onPressed: busy ? null : () => runUpload(context, c, invoice),
                icon: const Icon(Icons.cloud_upload_outlined),
                label: const Text('Upload to Proton Drive'),
              )
            else ...[
              OutlinedButton.icon(
                onPressed: busy || entries.isEmpty ? null : () => _generate(cl),
                icon: const Icon(Icons.description_outlined),
                label: Text(invoice == null ? 'Make draft invoice' : 'Make draft again'),
              ),
              if (invoice != null) ...[
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: busy ? null : () => issueInvoice(context, c, invoice),
                  icon: const Icon(Icons.lock_outline),
                  label: Text('Issue ${invoice.number}'),
                ),
              ],
            ],
          ]),
        ),
      ]),
    );
  }

  String _invoiceLine(Client client, InvoiceRecord? invoice) {
    final cancelled = c.invoicesFor(client.id, period).where((r) => r.creditedBy.isNotEmpty);
    final before = cancelled.isEmpty
        ? ''
        : ' (${cancelled.map((r) => '${r.number} cancelled by ${r.creditedBy}').join(', ')})';
    if (invoice == null) return 'No invoice for this month yet.$before';
    if (invoice.isDraft) {
      return 'Draft ${invoice.number}, dated ${formatDate(invoice.issueDate)}: not issued yet.$before';
    }
    final upload = invoice.uploadedAt == null
        ? 'Not uploaded yet.'
        : 'Uploaded ${formatDate(invoice.uploadedAt!)}.';
    return '${invoice.number} issued ${formatDate(invoice.issueDate)}, due '
        '${formatDate(invoice.dueDate)}, locked. $upload$before';
  }
}

/// Confirms the invoice number and lets you change the invoice date.
/// Returns the chosen invoice date, or null when cancelled.
class MakeInvoiceDialog extends StatefulWidget {
  const MakeInvoiceDialog({
    super.key,
    required this.number,
    required this.issueDate,
    required this.termsDays,
    required this.remake,
  });

  final String number;
  final DateTime issueDate;
  final int termsDays;
  final bool remake;

  @override
  State<MakeInvoiceDialog> createState() => _MakeInvoiceDialogState();
}

class _MakeInvoiceDialogState extends State<MakeInvoiceDialog> {
  late DateTime issue = widget.issueDate;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.remake
          ? 'Make draft ${widget.number} again'
          : 'Make draft ${widget.number}'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event),
            title: Text('Invoice date ${formatInvoiceDate(issue)}'),
            subtitle: Text('Due ${formatInvoiceDate(dueDateFor(issue, widget.termsDays))} '
                '(Net ${widget.termsDays})'),
            trailing: const Text('Change'),
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: issue,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
              );
              if (picked != null) setState(() => issue = dateOnly(picked));
            },
          ),
          Text(widget.remake
              ? 'The draft files are replaced and keep the same invoice number. '
                  'The old ones move to the superseded folder.'
              : 'The PDF says DRAFT until you issue it. Issuing locks the invoice.'),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(context, issue), child: const Text('Make draft')),
      ],
    );
  }
}

class EntryDialog extends StatefulWidget {
  const EntryDialog({
    super.key,
    required this.client,
    required this.activities,
    required this.period,
    this.people = const [],
    this.yourName = '',
    this.entry,
    this.template,
    this.initialDate,
    this.today,
  });

  final Client client;
  final List<String> activities;
  final Period period;

  /// Others who can be picked as having done the work. Empty hides the
  /// choice, and the entry is yours.
  final List<Person> people;
  final String yourName;

  /// The entry being edited; null adds a new one.
  final TimeEntry? entry;

  /// Values to start a new entry with (the last entry, or a copied one).
  final TimeEntry? template;

  /// Date for a new entry. Null means today, or the month's first day when
  /// today is outside [period].
  final DateTime? initialDate;

  /// Defaults to the computer's date.
  final DateTime? today;

  @override
  State<EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<EntryDialog> {
  final _form = GlobalKey<FormState>();
  late DateTime date;
  late String personId;
  late final TextEditingController hours, project, activity, comment;

  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    final t = e ?? widget.template;
    final today = dateOnly(widget.today ?? DateTime.now());
    date = e?.date ?? widget.initialDate ?? _defaultDate(today);
    hours = TextEditingController(text: t == null ? '8' : formatHours(t.hours));
    project = TextEditingController(text: t?.project ?? '');
    activity = TextEditingController(text: t?.activity ?? '');
    comment = TextEditingController(text: t?.description ?? '');
    final who = t?.personId ?? '';
    personId = widget.people.any((x) => x.id == who) ? who : '';
  }

  /// Today when it is in the month shown; otherwise the day of the last
  /// entry in that month, or its first working day.
  DateTime _defaultDate(DateTime today) {
    final p = widget.period;
    if (p.contains(today)) return today;
    final last = widget.template;
    if (last != null && p.contains(last.date)) return last.date;
    var d = p.first;
    while (d.weekday >= DateTime.saturday) {
      d = d.add(const Duration(days: 1));
    }
    return d;
  }

  @override
  void dispose() {
    for (final x in [hours, project, activity, comment]) {
      x.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.entry == null ? 'Add hours' : 'Edit hours'),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event),
              title: Text(DateFormat('EEEE d MMMM yyyy', 'en_US').format(date)),
              trailing: const Text('Change'),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: date,
                  firstDate: DateTime(2000),
                  lastDate: DateTime(2100),
                );
                if (picked != null) setState(() => date = dateOnly(picked));
              },
            ),
            if (widget.people.isNotEmpty)
              PersonPicker(
                people: widget.people,
                yourName: widget.yourName,
                value: personId,
                onChanged: (v) => setState(() => personId = v),
              ),
            OptionDropdown(
                controller: project, label: 'Project', options: widget.client.projects, emptyLabel: 'None'),
            OptionDropdown(
                controller: activity, label: 'Activity', options: widget.activities, emptyLabel: 'None'),
            TextFormField(
              controller: comment,
              decoration: const InputDecoration(labelText: 'Comment'),
            ),
            TextFormField(
              controller: hours,
              decoration: const InputDecoration(labelText: 'Hours'),
              validator: (v) {
                final n = parseNumber(v ?? '');
                return n == null || n <= 0 || n > 24 ? 'Between 0 and 24' : null;
              },
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop(
              context,
              TimeEntry(
                id: widget.entry?.id,
                clientId: widget.client.id,
                date: date,
                hours: parseNumber(hours.text)!,
                description: comment.text.trim(),
                project: project.text.trim(),
                activity: activity.text.trim(),
                personId: personId,
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

typedef FillWeekdaysResult = ({
  double hours,
  String project,
  String activity,
  String comment,
  String personId,
});

/// Picks who did the work: you, or one of [people].
class PersonPicker extends StatelessWidget {
  const PersonPicker({
    super.key,
    required this.people,
    required this.yourName,
    required this.value,
    required this.onChanged,
  });

  final List<Person> people;
  final String yourName;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
        initialValue: value,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Who'),
        items: [
          DropdownMenuItem(value: '', child: Text(yourName.isEmpty ? 'You' : '$yourName (you)')),
          for (final x in people) DropdownMenuItem(value: x.id, child: Text(x.name)),
        ],
        onChanged: (v) => onChanged(v ?? ''),
      );
}

class FillWeekdaysDialog extends StatefulWidget {
  const FillWeekdaysDialog({
    super.key,
    required this.period,
    required this.projects,
    required this.activities,
    this.people = const [],
    this.yourName = '',
    this.template,
  });

  final Period period;
  final List<String> projects;
  final List<String> activities;
  final List<Person> people;
  final String yourName;
  final TimeEntry? template;

  @override
  State<FillWeekdaysDialog> createState() => _FillWeekdaysDialogState();
}

class _FillWeekdaysDialogState extends State<FillWeekdaysDialog> {
  final _form = GlobalKey<FormState>();
  late final hours =
      TextEditingController(text: widget.template == null ? '8' : formatHours(widget.template!.hours));
  late final project = TextEditingController(text: widget.template?.project ?? '');
  late final activity = TextEditingController(text: widget.template?.activity ?? '');
  late final comment = TextEditingController(text: widget.template?.description ?? '');
  late String personId = widget.people.any((x) => x.id == widget.template?.personId)
      ? widget.template!.personId
      : '';

  @override
  void dispose() {
    for (final x in [hours, project, activity, comment]) {
      x.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Fill weekdays in ${widget.period.label}'),
      content: SizedBox(
        width: 460,
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Adds one entry on every Monday to Friday that has no hours yet. '
                'Edit or delete single days afterwards, e.g. holidays.'),
            if (widget.people.isNotEmpty)
              PersonPicker(
                people: widget.people,
                yourName: widget.yourName,
                value: personId,
                onChanged: (v) => setState(() => personId = v),
              ),
            OptionDropdown(
                controller: project, label: 'Project', options: widget.projects, emptyLabel: 'None'),
            OptionDropdown(
                controller: activity, label: 'Activity', options: widget.activities, emptyLabel: 'None'),
            TextFormField(controller: comment, decoration: const InputDecoration(labelText: 'Comment')),
            TextFormField(
              controller: hours,
              decoration: const InputDecoration(labelText: 'Hours per day'),
              validator: (v) {
                final n = parseNumber(v ?? '');
                return n == null || n <= 0 || n > 24 ? 'Between 0 and 24' : null;
              },
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop<FillWeekdaysResult>(context, (
              hours: parseNumber(hours.text)!,
              project: project.text.trim(),
              activity: activity.text.trim(),
              comment: comment.text.trim(),
              personId: personId,
            ));
          },
          child: const Text('Fill'),
        ),
      ],
    );
  }
}
