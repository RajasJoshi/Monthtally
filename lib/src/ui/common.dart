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
        padding: const EdgeInsets.only(top: 24, bottom: 10),
        child: Text(text,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.1)),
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

/// The content column of a page: centred, at most [maxWidth] wide, with
/// the page's usual side padding.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.child, this.maxWidth = 1240});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 28), child: child),
        ),
      );
}

/// A small figure with a label above it, e.g. "Hours" / "110.5".
class StatTile extends StatelessWidget {
  const StatTile(this.label, this.value, {super.key, this.icon, this.minWidth = 170});
  final String label;
  final String value;
  final IconData? icon;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Container(
        constraints: BoxConstraints(minWidth: minWidth),
        padding: const EdgeInsets.fromLTRB(16, 14, 20, 14),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 20, color: scheme.onPrimaryContainer),
            ),
            const SizedBox(width: 12),
          ],
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(label, style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 2),
            Text(value,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          ]),
        ]),
      ),
    );
  }
}

enum StatusTone { neutral, info, success, warning, muted }

/// A coloured pill for a state such as Draft, Issued or Uploaded.
class StatusChip extends StatelessWidget {
  const StatusChip(this.label, {super.key, this.tone = StatusTone.neutral, this.icon});
  final String label;
  final StatusTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (bg, fg) = switch (tone) {
      StatusTone.info => (scheme.primaryContainer, scheme.onPrimaryContainer),
      StatusTone.success => dark
          ? (const Color(0xFF1E3A2B), const Color(0xFF9FE0B5))
          : (const Color(0xFFDDF3E4), const Color(0xFF1B5E37)),
      StatusTone.warning => dark
          ? (const Color(0xFF45340F), const Color(0xFFF5D38A))
          : (const Color(0xFFFFF0CC), const Color(0xFF7A5300)),
      StatusTone.muted => (scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
      StatusTone.neutral => (scheme.secondaryContainer, scheme.onSecondaryContainer),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 4)],
        Text(label,
            style: Theme.of(context)
                .textTheme
                .labelMedium
                ?.copyWith(color: fg, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

/// A friendly empty page: an icon in a soft circle, a line of text and an
/// optional button.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.message, this.action});
  final IconData icon;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer.withValues(alpha: 0.6),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 36, color: theme.colorScheme.onPrimaryContainer),
          ),
          const SizedBox(height: 16),
          Text(message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ]),
      ),
    );
  }
}

/// Puts each [SectionTitle] and the widgets after it, up to the next one,
/// in a card of its own. Widgets before the first title stay as they are.
List<Widget> carded(List<Widget> children) {
  final out = <Widget>[];
  List<Widget>? section;
  void close() {
    if (section == null) return;
    out.add(Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: section!),
        ),
      ),
    ));
    section = null;
  }

  for (final w in children) {
    if (w is SectionTitle) {
      close();
      section = [w];
    } else if (section != null) {
      section!.add(w);
    } else {
      out.add(w);
    }
  }
  close();
  return out;
}
