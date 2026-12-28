import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../billing.dart';
import '../models.dart';
import 'common.dart';

class ClientsPage extends StatefulWidget {
  const ClientsPage({super.key, required this.controller});
  final AppController controller;

  @override
  State<ClientsPage> createState() => _ClientsPageState();
}

class _ClientsPageState extends State<ClientsPage> {
  bool showArchived = false;

  AppController get controller => widget.controller;

  Future<void> _edit(BuildContext context, [Client? client]) async {
    final saved = await showDialog<ClientEdit>(
      context: context,
      builder: (_) => ClientDialog(
        client: client,
        defaultCurrency: controller.settings.defaultCurrency,
      ),
    );
    if (saved != null) {
      await controller.saveClient(saved.client, renamedProjects: saved.renamedProjects);
    }
  }

  Future<void> _remove(BuildContext context, Client c) async {
    final keep = controller.hasRecords(c.id);
    final ok = keep
        ? await confirm(context, 'Archive ${c.name}?',
            '${c.name} has hours or invoices, so it is archived, not deleted: it '
                'leaves the timesheet and this list, and all its hours, invoices '
                'and files stay. You can restore it any time.',
            action: 'Archive')
        : await confirm(context, 'Delete ${c.name}?',
            '${c.name} has no hours or invoices yet, so it is deleted.');
    if (ok) await controller.removeClient(c.id);
  }

  Widget _tile(BuildContext context, Client c) {
    final tax = c.taxRatePercent == 0
        ? 'no tax'
        : '${c.taxLabel.isEmpty ? 'Tax' : c.taxLabel} ${formatHours(c.taxRatePercent)}%';
    final keep = controller.hasRecords(c.id);
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      leading: CircleAvatar(
        backgroundColor: c.archived ? scheme.surfaceContainerHighest : scheme.primaryContainer,
        foregroundColor: c.archived ? scheme.onSurfaceVariant : scheme.onPrimaryContainer,
        child: Text(c.name.trim().isEmpty ? '?' : c.name.trim()[0].toUpperCase()),
      ),
      title: Text(c.archived ? '${c.name} (archived)' : c.name,
          style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text('${c.itemName}, ${formatMoney(c.hourlyRate, c.currency)} per hour, $tax'
          '${c.projects.isEmpty ? '' : '  ·  projects: ${c.projects.join(', ')}'}'),
      onTap: () => _edit(context, c),
      trailing: c.archived
          ? TextButton(
              onPressed: () => controller.restoreClient(c.id),
              child: const Text('Restore'))
          : IconButton(
              tooltip: keep ? 'Archive client' : 'Delete client',
              icon: Icon(keep ? Icons.archive_outlined : Icons.delete_outline),
              onPressed: () => _remove(context, c),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final clients = [
      ...controller.clients,
      if (showArchived) ...controller.archivedClients,
    ];
    final archivedCount = controller.archivedClients.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Clients (Bill To)'), actions: [
        if (archivedCount > 0)
          TextButton(
            onPressed: () => setState(() => showArchived = !showArchived),
            child: Text(showArchived ? 'Hide archived' : 'Show archived ($archivedCount)'),
          ),
        const SizedBox(width: 16),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context),
        icon: const Icon(Icons.add),
        label: const Text('Add client'),
      ),
      body: clients.isEmpty
          ? const EmptyState(
              icon: Icons.business_outlined,
              message: 'No clients yet. Add one to start a timesheet.')
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: clients.length,
              itemBuilder: (context, i) => PageBody(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(child: _tile(context, clients[i])),
                ),
              ),
            ),
    );
  }
}

/// What the client form returns: the client and any projects renamed.
class ClientEdit {
  ClientEdit(this.client, this.renamedProjects);
  final Client client;

  /// Old name -> new name, so existing hours follow the rename.
  final Map<String, String> renamedProjects;
}

class _ProjectRow {
  _ProjectRow(this.name, {this.original});
  String name;

  /// The name it had when the form opened; null for a project added now.
  final String? original;
}

class ClientDialog extends StatefulWidget {
  const ClientDialog({super.key, this.client, this.defaultCurrency = 'INR'});
  final Client? client;
  final String defaultCurrency;

  @override
  State<ClientDialog> createState() => _ClientDialogState();
}

class _ClientDialogState extends State<ClientDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController name, address, email, currency, rate, taxLabel,
      taxRate, reference, itemName, newProject;
  late final List<_ProjectRow> projects;
  String? projectError;

  @override
  void initState() {
    super.initState();
    final c = widget.client;
    name = TextEditingController(text: c?.name ?? '');
    address = TextEditingController(text: c?.address ?? '');
    email = TextEditingController(text: c?.email ?? '');
    currency = TextEditingController(text: c?.currency ?? widget.defaultCurrency);
    rate = TextEditingController(text: c == null ? '' : formatHours(c.hourlyRate));
    taxLabel = TextEditingController(text: c?.taxLabel ?? '');
    taxRate = TextEditingController(text: c == null ? '0' : formatHours(c.taxRatePercent));
    reference = TextEditingController(text: c?.reference ?? '');
    itemName = TextEditingController(text: c?.itemName ?? 'Software Development');
    projects = [for (final p in c?.projects ?? const <String>[]) _ProjectRow(p, original: p)];
    newProject = TextEditingController();
  }

  @override
  void dispose() {
    for (final t in [name, address, email, currency, rate, taxLabel, taxRate, reference, itemName, newProject]) {
      t.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    // A project typed but not added yet still counts.
    if (newProject.text.trim().isNotEmpty) {
      _addProject();
      if (projectError != null) return;
    }
    final c = Client(
      id: widget.client?.id,
      name: name.text.trim(),
      address: address.text.trim(),
      email: email.text.trim(),
      currency: currency.text.trim().toUpperCase(),
      hourlyRate: parseNumber(rate.text)!,
      taxLabel: taxLabel.text.trim(),
      taxRatePercent: parseNumber(taxRate.text) ?? 0,
      reference: reference.text.trim(),
      itemName: itemName.text.trim(),
      projects: [for (final p in projects) p.name],
      // Other people's rates are set with each person in Settings.
      personRates: Map.of(widget.client?.personRates ?? const {}),
    );
    Navigator.pop(context, ClientEdit(c, {
      for (final p in projects)
        if (p.original != null && p.original != p.name) p.original!: p.name,
    }));
  }

  /// Error text when [name] is empty or already in the list (except [self]).
  String? _checkName(String name, [_ProjectRow? self]) {
    if (name.isEmpty) return 'Enter a name';
    final taken = projects.any(
        (p) => !identical(p, self) && p.name.toLowerCase() == name.toLowerCase());
    return taken ? '$name is already in the list' : null;
  }

  void _addProject() {
    final name = newProject.text.trim();
    final error = _checkName(name);
    setState(() {
      projectError = error;
      if (error == null) {
        projects.add(_ProjectRow(name));
        newProject.clear();
      }
    });
  }

  Future<void> _renameProject(_ProjectRow row) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(
        name: row.name,
        note: row.original != null
            ? 'Hours already logged under this project get the new name too.'
            : null,
      ),
    );
    if (name == null || name == row.name) return;
    final error = _checkName(name, row);
    setState(() {
      projectError = error;
      if (error == null) row.name = name;
    });
  }

  Widget _projectsEditor(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Projects', style: theme.textTheme.titleSmall),
        Text('Offered in the Project column of the timesheet. The invoice stays '
            'one line for all projects. New projects you add when logging hours '
            'are added here too.',
            style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        if (projects.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('No projects yet.'),
          ),
        for (final p in projects)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.folder_outlined, size: 20),
            title: Text(p.name),
            subtitle: p.original != null && p.original != p.name
                ? Text('was ${p.original}')
                : null,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: 'Rename ${p.name}',
                icon: const Icon(Icons.edit_outlined, size: 20),
                onPressed: () => _renameProject(p),
              ),
              IconButton(
                tooltip: 'Remove ${p.name}',
                icon: const Icon(Icons.close, size: 20),
                onPressed: () => setState(() => projects.remove(p)),
              ),
            ]),
          ),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: TextField(
              controller: newProject,
              decoration: InputDecoration(
                  labelText: 'New project', errorText: projectError),
              onSubmitted: (_) => _addProject(),
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton.icon(
              onPressed: _addProject,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add project'),
            ),
          ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    String? required(String? v) => (v ?? '').trim().isEmpty ? 'Required' : null;
    String? number(String? v, {bool allowZero = true}) {
      final n = parseNumber(v ?? '');
      if (n == null || n < 0 || (!allowZero && n == 0)) return 'Enter a number';
      return null;
    }

    return AlertDialog(
      title: Text(widget.client == null ? 'Add client' : 'Edit client'),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
              TextFormField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Name (Bill To)'),
                  validator: required),
              TextFormField(
                  controller: address,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(labelText: 'Billing address')),
              TextFormField(
                controller: itemName,
                decoration: const InputDecoration(
                    labelText: 'Invoice line item',
                    helperText: 'Subject reads "<item> work done for <month>"'),
                validator: required,
              ),
              TextFormField(
                  controller: email,
                  decoration: const InputDecoration(labelText: 'Email (optional)')),
              Row(children: [
                SizedBox(
                  width: 180,
                  child: OptionDropdown(
                    controller: currency,
                    label: 'Currency',
                    options: commonCurrencies,
                    normalize: (v) => v.toUpperCase(),
                    validateNew: checkCurrencyCode,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: TextFormField(
                    controller: rate,
                    decoration: const InputDecoration(labelText: 'Hourly rate'),
                    validator: (v) => number(v, allowZero: false),
                  ),
                ),
              ]),
              Row(children: [
                Expanded(
                  child: TextFormField(
                      controller: taxLabel,
                      decoration:
                          const InputDecoration(labelText: 'Tax name, e.g. GST or VAT')),
                ),
                const SizedBox(width: 16),
                SizedBox(
                  width: 120,
                  child: TextFormField(
                    controller: taxRate,
                    decoration: const InputDecoration(labelText: 'Tax %'),
                    validator: number,
                  ),
                ),
              ]),
              TextFormField(
                  controller: reference,
                  decoration: const InputDecoration(
                      labelText: 'PO or contract reference (optional)')),
              _projectsEditor(context),
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

/// Asks for a new project name. Owns its text controller so it is only
/// disposed once the dialog has fully closed.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.name, this.note});
  final String name;
  final String? note;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final ctrl = TextEditingController(text: widget.name);

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Rename ${widget.name}'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'New name'),
              onSubmitted: (v) => Navigator.pop(context, v.trim()),
            ),
            if (widget.note != null) ...[
              const SizedBox(height: 12),
              Text(widget.note!),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, ctrl.text.trim()),
              child: const Text('Rename')),
        ],
      );
}
