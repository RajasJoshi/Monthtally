import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../billing.dart';
import '../models.dart';
import 'common.dart';

/// The People part of Settings: everyone besides you whose hours you enter,
/// each with an hourly rate per client. Changes are saved straight away.
class PeopleSection extends StatefulWidget {
  const PeopleSection({super.key, required this.controller});
  final AppController controller;

  @override
  State<PeopleSection> createState() => _PeopleSectionState();
}

class _PeopleSectionState extends State<PeopleSection> {
  bool showArchived = false;

  AppController get c => widget.controller;

  Future<void> _edit([Person? person]) async {
    final result = await showDialog<PersonEdit>(
      context: context,
      builder: (_) => PersonDialog(
        person: person,
        clients: c.clients,
        takenNames: [
          c.settings.userNameForTimesheet,
          for (final x in c.settings.people)
            if (x.id != person?.id) x.name,
        ],
      ),
    );
    if (result == null) return;
    try {
      await c.savePerson(result.person, rates: result.rates);
    } catch (e) {
      if (mounted) showMessage(context, e is ArgumentError ? '${e.message}' : '$e', error: true);
    }
  }

  Future<void> _remove(Person x) async {
    final keep = c.personHasEntries(x.id);
    final ok = keep
        ? await confirm(context, 'Archive ${x.name}?',
            '${x.name} has hours, so they are archived, not deleted: they leave the '
                'list when you add hours, and all their hours and rates stay. '
                'You can restore them any time.',
            action: 'Archive')
        : await confirm(context, 'Delete ${x.name}?',
            '${x.name} has no hours yet, so they are deleted.');
    if (ok) await c.removePerson(x.id);
  }

  String _rates(Person x) {
    final parts = [
      for (final cl in c.clients)
        '${cl.name} ${formatMoney(cl.rateFor(x.id), cl.currency)}'
            '${cl.personRates.containsKey(x.id) ? '' : ' (client rate)'}',
    ];
    return parts.isEmpty ? 'No clients yet' : '${parts.join(', ')} per hour';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final people = [...c.people, if (showArchived) ...c.archivedPeople];
        final archived = c.archivedPeople.length;
        final you = c.settings.userNameForTimesheet;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionTitle('People'),
          Text(
            'Others whose hours you enter, each billed at their own rate. Your own hours '
            'are billed at the client\'s rate${you.isEmpty ? '' : ' as $you'}. The invoice '
            'stays one line with everyone\'s hours.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          for (final x in people)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(x.archived ? '${x.name} (archived)' : x.name),
              subtitle: Text(_rates(x)),
              onTap: () => _edit(x),
              trailing: x.archived
                  ? TextButton(
                      onPressed: () => c.restorePerson(x.id), child: const Text('Restore'))
                  : IconButton(
                      tooltip: c.personHasEntries(x.id) ? 'Archive person' : 'Delete person',
                      icon: Icon(c.personHasEntries(x.id)
                          ? Icons.archive_outlined
                          : Icons.delete_outline),
                      onPressed: () => _remove(x),
                    ),
            ),
          Row(children: [
            OutlinedButton.icon(
              onPressed: () => _edit(),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Add person'),
            ),
            if (archived > 0) ...[
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => setState(() => showArchived = !showArchived),
                child: Text(showArchived ? 'Hide archived' : 'Show archived ($archived)'),
              ),
            ],
          ]),
        ]);
      },
    );
  }
}

/// A person and their rate for each client (client id to rate; null means
/// the client's own rate).
class PersonEdit {
  PersonEdit(this.person, this.rates);
  final Person person;
  final Map<String, double?> rates;
}

class PersonDialog extends StatefulWidget {
  const PersonDialog({
    super.key,
    this.person,
    required this.clients,
    this.takenNames = const [],
  });

  /// The person being edited; null adds a new one.
  final Person? person;
  final List<Client> clients;
  final List<String> takenNames;

  @override
  State<PersonDialog> createState() => _PersonDialogState();
}

class _PersonDialogState extends State<PersonDialog> {
  final _form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.person?.name ?? '');
  late final rates = {
    for (final cl in widget.clients)
      cl.id: TextEditingController(
          text: widget.person == null || !cl.personRates.containsKey(widget.person!.id)
              ? ''
              : formatHours(cl.personRates[widget.person!.id]!)),
  };

  @override
  void dispose() {
    name.dispose();
    for (final x in rates.values) {
      x.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.person == null ? 'Add person' : 'Edit ${widget.person!.name}'),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
            TextFormField(
              controller: name,
              autofocus: widget.person == null,
              decoration: const InputDecoration(
                  labelText: 'Name', helperText: 'Shown in the timesheet\'s User column.'),
              validator: (v) {
                final n = (v ?? '').trim();
                if (n.isEmpty) return 'Enter a name';
                final taken =
                    widget.takenNames.any((t) => t.trim().toLowerCase() == n.toLowerCase());
                return taken ? 'Already on the list' : null;
              },
            ),
            for (final cl in widget.clients)
              TextFormField(
                controller: rates[cl.id],
                decoration: InputDecoration(
                  labelText: 'Hourly rate for ${cl.name} (${cl.currency})',
                  helperText:
                      'Empty means the client\'s rate, ${formatMoney(cl.hourlyRate, cl.currency)}.',
                ),
                validator: (v) {
                  if ((v ?? '').trim().isEmpty) return null;
                  final n = parseNumber(v!);
                  return n == null || n < 0 ? 'A number, or empty' : null;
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
            final old = widget.person;
            Navigator.pop(
              context,
              PersonEdit(
                Person(id: old?.id, name: name.text.trim(), archived: old?.archived ?? false),
                {
                  for (final e in rates.entries)
                    e.key: e.value.text.trim().isEmpty ? null : parseNumber(e.value.text),
                },
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
