import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app_controller.dart';
import '../billing.dart';
import '../import/import_plan.dart';
import '../import/timesheet_import.dart';
import 'common.dart';

/// Asks for old Excel timesheets and invoice PDFs, then shows the preview.
Future<void> pickAndImport(BuildContext context, AppController c) async {
  final files = await openFiles(acceptedTypeGroups: const [
    XTypeGroup(label: 'Timesheets (.xlsx) and invoices (.pdf)', extensions: ['xlsx', 'pdf']),
  ]);
  if (files.isEmpty || !context.mounted) return;
  await importFiles(context, c, files.map((f) => f.path).toList());
}

/// Reads [paths] and shows the import preview. Nothing is saved until the
/// preview's Import button is pressed.
Future<void> importFiles(BuildContext context, AppController c, List<String> paths) async {
  final sheets = <TimesheetImport>[];
  final invoices = <InvoiceImport>[];
  final failed = <String>[];
  for (final path in paths) {
    final ext = p.extension(path).toLowerCase();
    try {
      if (ext == '.xlsx') {
        sheets.add(await c.readTimesheetForImport(path));
      } else if (ext == '.pdf') {
        invoices.add(await c.readInvoiceForImport(path));
      } else {
        failed.add('${p.basename(path)}: only .xlsx timesheets and .pdf invoices can be imported.');
      }
    } catch (e) {
      failed.add('${p.basename(path)}: $e');
    }
  }
  if (!context.mounted) return;
  if (sheets.isEmpty && invoices.isEmpty) {
    showMessage(context, failed.join('\n'), error: true);
    return;
  }
  final summary = await showDialog<ImportSummary>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ImportPreviewDialog(
        controller: c, timesheets: sheets, invoices: invoices, failed: failed),
  );
  if (summary != null && context.mounted) showMessage(context, summary.text);
}

class ImportPreviewDialog extends StatefulWidget {
  const ImportPreviewDialog({
    super.key,
    required this.controller,
    required this.timesheets,
    required this.invoices,
    this.failed = const [],
  });

  final AppController controller;
  final List<TimesheetImport> timesheets;
  final List<InvoiceImport> invoices;
  final List<String> failed;

  @override
  State<ImportPreviewDialog> createState() => _ImportPreviewDialogState();
}

class _ImportPreviewDialogState extends State<ImportPreviewDialog> {
  var _busy = false;
  String? _error;

  AppController get c => widget.controller;

  bool get _ready {
    final sheets = widget.timesheets.where((t) => t.include);
    final bills = widget.invoices.where((i) => i.include);
    if (sheets.isEmpty && bills.isEmpty) return false;
    if (sheets.any((t) => t.clientId == null)) return false;
    if (bills.any((i) => c.invoiceProblems(i).isNotEmpty)) return false;
    final numbers = bills.map((i) => i.number.trim()).toList();
    return numbers.toSet().length == numbers.length;
  }

  Future<void> _import() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await c.applyImport(widget.timesheets, widget.invoices);
      if (mounted) Navigator.pop(context, s);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final picked = widget.invoices.where((i) => i.include).map((i) => i.number.trim());
    final next = peekInvoiceNumber(c.settings, [...c.data.invoices.map((r) => r.number), ...picked]);
    final count = widget.timesheets.where((t) => t.include).length +
        widget.invoices.where((i) => i.include).length;
    return AlertDialog(
      title: const Text('Import old files'),
      content: SizedBox(
        width: 820,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
              'Check each file before anything is saved. Hours you can also change later '
              'on the Timesheet page; imported invoices are locked once saved.',
              style: theme.textTheme.bodyMedium,
            ),
            for (final f in widget.failed)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Can\'t import $f',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
              ),
            for (final t in widget.timesheets)
              _TimesheetCard(
                  key: ObjectKey(t), controller: c, item: t, onChanged: () => setState(() {})),
            for (final i in widget.invoices)
              _InvoiceCard(
                  key: ObjectKey(i), controller: c, item: i, onChanged: () => setState(() {})),
            const SizedBox(height: 12),
            Text(
              'A backup of your data is made before the import. Imported invoice numbers '
              'are never used again; your next new invoice is $next.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error)),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton.icon(
          onPressed: _busy || !_ready ? null : _import,
          icon: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.download_done),
          label: Text(count == 1 ? 'Import 1 file' : 'Import $count files'),
        ),
      ],
    );
  }
}

class _FileHeader extends StatelessWidget {
  const _FileHeader({required this.icon, required this.name, required this.include,
      required this.onInclude, this.subtitle, this.trailing});
  final IconData icon;
  final String name;
  final bool include;
  final ValueChanged<bool>? onInclude;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(children: [
      Checkbox(value: include, onChanged: onInclude == null ? null : (v) => onInclude!(v ?? false)),
      Icon(icon, color: theme.colorScheme.primary),
      const SizedBox(width: 8),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          if (subtitle != null) Text(subtitle!, style: theme.textTheme.bodySmall),
        ]),
      ),
      ?trailing,
    ]);
  }
}

Widget _notes(BuildContext context, List<String> lines, {required bool error}) {
  if (lines.isEmpty) return const SizedBox.shrink();
  final theme = Theme.of(context);
  final color = error ? theme.colorScheme.error : theme.colorScheme.tertiary;
  return Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final l in lines)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(error ? Icons.error_outline : Icons.info_outline, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(child: Text(l, style: theme.textTheme.bodySmall?.copyWith(color: color))),
        ]),
    ]),
  );
}

class _TimesheetCard extends StatelessWidget {
  const _TimesheetCard({super.key, required this.controller, required this.item, required this.onChanged});
  final AppController controller;
  final TimesheetImport item;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final t = item;
    final theme = Theme.of(context);
    final rows = t.rows.toList();
    final months = {for (final r in rows) Period.of(r.date)}.toList()..sort();
    final hours = round2(rows.fold<double>(0, (s, r) => s + r.hours));
    final dupes = c.importDuplicates(t);
    final clients = c.data.clients.where((x) => !x.archived || x.id == t.clientId).toList();
    final invoiced = <String>[
      if (t.clientId != null)
        for (final m in months)
          if (c.invoiceFor(t.clientId!, m) case final r?) '${m.label} already has ${r.number}',
    ];
    final notes = <String>[
      if (dupes > 0)
        '$dupes of ${rows.length} rows are already in Monthtally and will be skipped.',
      if (invoiced.isNotEmpty)
        '${invoiced.join('; ')}. The hours are added for your records and Analytics; '
            'the invoice stays as it is.',
      ...t.read.warnings.take(4),
      if (t.read.warnings.length > 4) 'and ${t.read.warnings.length - 4} more rows left out.',
    ];
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _FileHeader(
            icon: Icons.table_chart_outlined,
            name: t.fileName,
            include: t.include,
            onInclude: (v) {
              t.include = v;
              onChanged();
            },
            subtitle: '${t.read.sheet}: ${rows.length} rows, ${formatHours(hours)} hours, '
                '${months.isEmpty ? 'no months' : months.length == 1 ? months.single.label : '${months.first.label} to ${months.last.label}'}',
          ),
          if (t.include) ...[
            Padding(
              padding: const EdgeInsets.only(left: 40, top: 8),
              child: Wrap(spacing: 12, runSpacing: 12, children: [
                SizedBox(
                  width: 260,
                  child: DropdownButtonFormField<String>(
                    initialValue: t.clientId,
                    isExpanded: true,
                    decoration: InputDecoration(
                        labelText: 'Client',
                        errorText: t.clientId == null ? 'Pick the client' : null),
                    items: [
                      for (final x in clients) DropdownMenuItem(value: x.id, child: Text(x.name)),
                    ],
                    onChanged: (v) {
                      t.clientId = v;
                      onChanged();
                    },
                  ),
                ),
                for (final user in t.people.keys)
                  SizedBox(
                    width: 260,
                    child: _PersonPicker(
                      controller: c,
                      user: user,
                      value: t.people[user]!,
                      onChanged: (v) {
                        t.people[user] = v;
                        onChanged();
                      },
                    ),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 40),
              child: _notes(context, notes, error: false),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 28),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                title: Text('Rows (${t.read.rows.length})', style: theme.textTheme.bodyMedium),
                children: [_RowsTable(item: t, controller: c, onChanged: onChanged)],
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

class _PersonPicker extends StatelessWidget {
  const _PersonPicker({required this.controller, required this.user, required this.value,
      required this.onChanged});
  final AppController controller;
  final String user;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final shown = user.isEmpty ? '(empty)' : user;
    final options = <String, String>{
      '': 'You (${c.settings.userNameForTimesheet.isEmpty ? 'you' : c.settings.userNameForTimesheet})',
      for (final x in c.settings.people) x.id: x.archived ? '${x.name} (archived)' : x.name,
      if (user.trim().isNotEmpty &&
          !c.settings.people.any((x) => x.name.toLowerCase() == user.trim().toLowerCase()))
        '$newPersonPrefix${user.trim()}': 'New person: ${user.trim()}',
    };
    return DropdownButtonFormField<String>(
      initialValue: options.containsKey(value) ? value : '',
      isExpanded: true,
      decoration: InputDecoration(labelText: 'User "$shown" is'),
      items: [
        for (final e in options.entries)
          DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (v) => onChanged(v ?? ''),
    );
  }
}

class _RowsTable extends StatelessWidget {
  const _RowsTable({required this.item, required this.controller, required this.onChanged});
  final TimesheetImport item;
  final AppController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final t = item;
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    Widget cell(String s, {int flex = 2, TextAlign align = TextAlign.start}) => Expanded(
          flex: flex,
          child: Text(s, style: style, overflow: TextOverflow.ellipsis, textAlign: align),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Column(children: [
        Row(children: [
          const SizedBox(width: 40),
          for (final (h, f) in [('Date', 2), ('User', 2), ('Project', 2), ('Activity', 2), ('Comment', 5)])
            Expanded(flex: f, child: Text(h, style: style?.copyWith(fontWeight: FontWeight.w700))),
          Expanded(
              child: Text('Hours',
                  textAlign: TextAlign.end, style: style?.copyWith(fontWeight: FontWeight.w700))),
        ]),
        for (final r in t.read.rows)
          Row(children: [
            SizedBox(
              width: 40,
              child: Checkbox(
                visualDensity: VisualDensity.compact,
                value: !t.skipRows.contains(r.row),
                onChanged: (v) {
                  if (v ?? false) {
                    t.skipRows.remove(r.row);
                  } else {
                    t.skipRows.add(r.row);
                  }
                  onChanged();
                },
              ),
            ),
            cell(formatDate(r.date)),
            cell(r.user),
            cell(r.project),
            cell(r.activity),
            cell(r.comment, flex: 5),
            cell(formatHours(r.hours), flex: 1, align: TextAlign.end),
          ]),
      ]),
    );
  }
}

class _InvoiceCard extends StatefulWidget {
  const _InvoiceCard({super.key, required this.controller, required this.item, required this.onChanged});
  final AppController controller;
  final InvoiceImport item;
  final VoidCallback onChanged;

  @override
  State<_InvoiceCard> createState() => _InvoiceCardState();
}

class _InvoiceCardState extends State<_InvoiceCard> {
  late final number = TextEditingController(text: widget.item.number);
  late final issue = TextEditingController(text: _date(widget.item.issueDate));
  late final due = TextEditingController(text: _date(widget.item.dueDate));
  late final currency = TextEditingController(text: widget.item.currency);
  late final total = TextEditingController(
      text: widget.item.total == null ? '' : widget.item.total!.toStringAsFixed(2));

  static String _date(DateTime? d) => d == null ? '' : formatInvoiceDate(d);

  @override
  void dispose() {
    for (final x in [number, issue, due, currency, total]) {
      x.dispose();
    }
    super.dispose();
  }

  void _changed() => widget.onChanged();

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final i = widget.item;
    final problems = c.invoiceProblems(i);
    final warnings = c.invoiceWarnings(i);
    final clients = c.data.clients.where((x) => !x.archived || x.id == i.clientId).toList();
    final now = c.clock();
    final years = [for (var y = now.year + 1; y >= now.year - 12; y--) y];
    if (i.period != null && !years.contains(i.period!.year)) years.add(i.period!.year);
    Widget field(TextEditingController ctl, String label, double width, ValueChanged<String> set,
            {String? error, String? hint}) =>
        SizedBox(
          width: width,
          child: TextField(
            controller: ctl,
            decoration: InputDecoration(labelText: label, errorText: error, hintText: hint),
            onChanged: (v) {
              set(v);
              _changed();
            },
          ),
        );
    final read = i.read;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _FileHeader(
            icon: Icons.picture_as_pdf_outlined,
            name: i.fileName,
            include: i.include,
            onInclude: (v) {
              i.include = v;
              _changed();
            },
            subtitle: [
              if (read.billTo.isNotEmpty) 'Bill to ${read.billTo}',
              if (read.hours != null) '${formatHours(read.hours!)} hours',
            ].join(', ').ifEmpty(null),
            trailing: IconButton(
              tooltip: 'Open PDF',
              icon: const Icon(Icons.open_in_new),
              onPressed: () => openWithSystem(i.path),
            ),
          ),
          if (i.include)
            Padding(
              padding: const EdgeInsets.only(left: 40, top: 8),
              child: Wrap(spacing: 12, runSpacing: 12, children: [
                field(number, 'Invoice number', 160, (v) => i.number = v.trim()),
                SizedBox(
                  width: 240,
                  child: DropdownButtonFormField<String>(
                    initialValue: i.clientId,
                    isExpanded: true,
                    decoration: InputDecoration(
                        labelText: 'Client', errorText: i.clientId == null ? 'Pick the client' : null),
                    items: [
                      for (final x in clients) DropdownMenuItem(value: x.id, child: Text(x.name)),
                    ],
                    onChanged: (v) {
                      i.clientId = v;
                      final client = v == null ? null : c.clientById(v);
                      if (currency.text.trim().isEmpty && client != null) {
                        currency.text = client.currency;
                        i.currency = client.currency;
                      }
                      _changed();
                    },
                  ),
                ),
                SizedBox(
                  width: 170,
                  child: DropdownButtonFormField<int>(
                    initialValue: i.period?.month,
                    isExpanded: true,
                    decoration: InputDecoration(
                        labelText: 'Month billed', errorText: i.period == null ? 'Pick' : null),
                    items: [
                      for (var m = 1; m <= 12; m++)
                        DropdownMenuItem(value: m, child: Text(DateFormatNames.months[m - 1])),
                    ],
                    onChanged: (m) {
                      if (m == null) return;
                      i.period = Period(i.period?.year ?? now.year, m);
                      _changed();
                    },
                  ),
                ),
                SizedBox(
                  width: 120,
                  child: DropdownButtonFormField<int>(
                    initialValue: i.period?.year,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Year'),
                    items: [for (final y in years) DropdownMenuItem(value: y, child: Text('$y'))],
                    onChanged: (y) {
                      if (y == null) return;
                      i.period = Period(y, i.period?.month ?? 1);
                      _changed();
                    },
                  ),
                ),
                field(issue, 'Invoice date', 150, (v) => i.issueDate = parseLooseDate(v),
                    hint: 'dd/mm/yyyy',
                    error: issue.text.trim().isNotEmpty && i.issueDate == null ? 'Not a date' : null),
                field(due, 'Due date', 150, (v) => i.dueDate = parseLooseDate(v),
                    hint: 'dd/mm/yyyy',
                    error: due.text.trim().isNotEmpty && i.dueDate == null ? 'Not a date' : null),
                field(currency, 'Currency', 110, (v) => i.currency = v.trim().toUpperCase()),
                field(total, 'Total', 150, (v) => i.total = parseNumber(v.replaceAll(',', ''))),
              ]),
            ),
          if (i.include)
            Padding(
              padding: const EdgeInsets.only(left: 40),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _notes(context, problems, error: true),
                _notes(context, warnings, error: false),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// English month names for the month picker.
abstract final class DateFormatNames {
  static const months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
    'September', 'October', 'November', 'December',
  ];
}

extension on String {
  String? ifEmpty(String? other) => isEmpty ? other : this;
}
