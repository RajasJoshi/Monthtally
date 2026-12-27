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

/// A dropdown with an arrow for fields that have set options (project,
/// activity, currency). The last item, "Add new…", asks for a value that
/// isn't in the list yet; it is picked and offered again next time (the
/// app remembers new projects and activities when you save).
///
/// The chosen value is kept in [controller], so forms read it like a text
/// field.
class OptionDropdown extends StatefulWidget {
  const OptionDropdown({
    super.key,
    required this.controller,
    required this.label,
    required this.options,
    this.emptyLabel,
    this.helperText,
    this.normalize,
    this.validateNew,
  });

  final TextEditingController controller;
  final String label;
  final List<String> options;

  /// Text for "no value". Null means a value is required.
  final String? emptyLabel;
  final String? helperText;

  /// Applied to a new value, e.g. upper case for currency codes.
  final String Function(String)? normalize;

  /// Error text for a new value, or null when it is fine.
  final String? Function(String)? validateNew;

  @override
  State<OptionDropdown> createState() => _OptionDropdownState();
}

class _OptionDropdownState extends State<OptionDropdown> {
  static const _add = '\u0000add';
  final _added = <String>[];
  var _rebuild = 0;

  List<String> get _values {
    final current = widget.controller.text;
    final seen = <String>{};
    return [
      for (final v in [...widget.options, ..._added, if (current.isNotEmpty) current])
        if (v.isNotEmpty && seen.add(v)) v,
    ];
  }

  Future<void> _addNew() async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _AddValueDialog(
        label: widget.label,
        existing: _values,
        normalize: widget.normalize,
        validate: widget.validateNew,
      ),
    );
    setState(() {
      if (value != null && value.isNotEmpty) {
        if (!_values.contains(value)) _added.add(value);
        widget.controller.text = value;
      }
      _rebuild++; // shows the chosen value again instead of "Add new…"
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.controller.text;
    return DropdownButtonFormField<String>(
      key: ValueKey('$_rebuild'),
      initialValue: current.isEmpty && widget.emptyLabel == null ? null : current,
      isExpanded: true,
      decoration: InputDecoration(labelText: widget.label, helperText: widget.helperText),
      validator: (_) => widget.emptyLabel == null && widget.controller.text.isEmpty
          ? 'Pick one, or add a new one'
          : null,
      items: [
        if (widget.emptyLabel != null)
          DropdownMenuItem(value: '', child: Text(widget.emptyLabel!)),
        for (final v in _values) DropdownMenuItem(value: v, child: Text(v)),
        const DropdownMenuItem(
          value: _add,
          child: Row(children: [
            Icon(Icons.add, size: 18),
            SizedBox(width: 8),
            Flexible(child: Text('Add new…', overflow: TextOverflow.ellipsis)),
          ]),
        ),
      ],
      onChanged: (v) {
        if (v == _add) {
          _addNew();
        } else {
          setState(() => widget.controller.text = v ?? '');
        }
      },
    );
  }
}

class _AddValueDialog extends StatefulWidget {
  const _AddValueDialog({
    required this.label,
    required this.existing,
    this.normalize,
    this.validate,
  });

  final String label;
  final List<String> existing;
  final String Function(String)? normalize;
  final String? Function(String)? validate;

  @override
  State<_AddValueDialog> createState() => _AddValueDialogState();
}

class _AddValueDialogState extends State<_AddValueDialog> {
  final _form = GlobalKey<FormState>();
  final text = TextEditingController();

  String get _value {
    final v = text.text.trim();
    return widget.normalize == null ? v : widget.normalize!(v);
  }

  void _done() {
    if (!_form.currentState!.validate()) return;
    // Picking an existing value by typing it is fine: it is just selected.
    final match = widget.existing
        .where((e) => e.toLowerCase() == _value.toLowerCase())
        .firstOrNull;
    Navigator.pop(context, match ?? _value);
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('New ${widget.label.toLowerCase()}'),
        content: SizedBox(
          width: 360,
          child: Form(
            key: _form,
            child: TextFormField(
              controller: text,
              autofocus: true,
              decoration: InputDecoration(labelText: widget.label),
              onFieldSubmitted: (_) => _done(),
              validator: (_) {
                if (_value.isEmpty) return 'Enter a name';
                return widget.validate?.call(_value);
              },
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _done, child: const Text('Add')),
        ],
      );
}
