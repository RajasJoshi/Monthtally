import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../billing.dart';
import '../models.dart';
import '../upload/uploader.dart';
import 'backups_section.dart';
import 'common.dart';
import 'people_section.dart';
import 'upload_flow.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});
  final AppController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _form = GlobalKey<FormState>();
  final t = <String, TextEditingController>{};
  late bool monthSubfolder;
  late String strategy;
  String? driveStatus;
  bool checking = false;

  AppController get c => widget.controller;

  TextEditingController _t(String key, String value) =>
      t.putIfAbsent(key, () => TextEditingController(text: value));

  @override
  void initState() {
    super.initState();
    final s = c.settings;
    final b = s.business;
    _t('name', b.name);
    _t('address', b.address);
    _t('email', b.email);
    _t('phone', b.phone);
    _t('taxId', b.taxId);
    _t('payment', b.paymentDetails);
    _t('title', s.invoiceTitle);
    _t('prefix', s.invoicePrefix);
    _t('digits', '${s.invoiceNumberDigits}');
    _t('next', '${s.nextInvoiceNumber}');
    _t('cnPrefix', s.creditNotePrefix);
    _t('cnNext', '${s.nextCreditNoteNumber}');
    _t('terms', '${s.paymentTermsDays}');
    _t('currency', s.defaultCurrency);
    _t('user', s.timesheetUserName);
    _t('activities', s.activities.join(', '));
    _t('signature', s.signatureImagePath);
    _t('notes', s.invoiceNotes);
    _t('outputDir', s.outputDir);
    _t('protonFolder', s.protonFolder);
    _t('cli', s.protonCliPath);
    monthSubfolder = s.protonSubfolders;
    strategy = s.protonFileConflictStrategy;
  }

  @override
  void dispose() {
    for (final x in t.values) {
      x.dispose();
    }
    super.dispose();
  }

  Settings _read() {
    return Settings(
      business: BusinessDetails(
        name: t['name']!.text.trim(),
        address: t['address']!.text.trim(),
        email: t['email']!.text.trim(),
        phone: t['phone']!.text.trim(),
        taxId: t['taxId']!.text.trim(),
        paymentDetails: t['payment']!.text.trim(),
      ),
      invoiceTitle: t['title']!.text.trim(),
      invoicePrefix: t['prefix']!.text,
      invoiceNumberDigits: int.parse(t['digits']!.text.trim()),
      nextInvoiceNumber: int.parse(t['next']!.text.trim()),
      creditNotePrefix: t['cnPrefix']!.text,
      nextCreditNoteNumber: int.parse(t['cnNext']!.text.trim()),
      paymentTermsDays: int.parse(t['terms']!.text.trim()),
      defaultCurrency: t['currency']!.text.trim().toUpperCase(),
      timesheetUserName: t['user']!.text.trim(),
      activities: [
        for (final a in t['activities']!.text.split(','))
          if (a.trim().isNotEmpty) a.trim(),
      ],
      signatureImagePath: t['signature']!.text.trim(),
      invoiceNotes: t['notes']!.text.trim(),
      outputDir: t['outputDir']!.text.trim(),
      protonFolder: t['protonFolder']!.text.trim(),
      protonSubfolders: monthSubfolder,
      protonCliPath: t['cli']!.text.trim(),
      protonFileConflictStrategy: strategy,
      // People are saved as you change them (see PeopleSection).
      people: c.settings.people,
    );
  }

  Future<bool> _save({bool quiet = false}) async {
    if (!_form.currentState!.validate()) return false;
    await c.saveSettings(_read());
    if (mounted && !quiet) showMessage(context, 'Settings saved.');
    return true;
  }

  Future<void> _pickSignature() async {
    final f = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Images', extensions: ['png', 'jpg', 'jpeg']),
    ]);
    if (f != null) setState(() => t['signature']!.text = f.path);
  }

  Future<void> _pickOutputDir() async {
    final d = await getDirectoryPath();
    if (d != null) setState(() => t['outputDir']!.text = d);
  }

  Future<void> _check() async {
    if (!await _save(quiet: true)) return;
    setState(() {
      checking = true;
      driveStatus = null;
    });
    final tool = await c.checkUploadTool(force: true);
    final status =
        tool.canUpload ? await c.uploader.checkStatus(c.settings.protonFolder) : tool;
    if (!mounted) return;
    final version = tool.message.isEmpty ? '' : '${tool.message}. ';
    setState(() {
      checking = false;
      driveStatus = switch (status.state) {
        DriveState.ready => '${version}Signed in, and ${c.settings.protonFolder} exists.',
        DriveState.folderMissing =>
          '${version}Signed in. ${c.settings.protonFolder} will be created on the first upload.',
        DriveState.signedOut => '${version}Not signed in yet.',
        DriveState.toolMissing || DriveState.toolTooOld => status.message,
        DriveState.error => 'Error: ${status.message}',
      };
    });
    if (status.state == DriveState.signedOut && mounted) {
      final ok = await showSignInDialog(context, c.uploader);
      if (ok) await _check();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = c.settings;
    final used = c.data.invoices.map((r) => r.number);
    final nextNumber = peekInvoiceNumber(s, used);
    final nextCredit = peekCreditNoteNumber(s, used);
    String? whole(String? v, {int min = 0, int max = 1 << 40}) {
      final n = int.tryParse((v ?? '').trim());
      return n == null || n < min || n > max ? 'Whole number from $min' : null;
    }
    final sigPath = t['signature']!.text.trim();
    Widget field(String key, String label,
            {String? help, int lines = 1, String? Function(String?)? validator}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            controller: t[key],
            minLines: lines,
            maxLines: lines == 1 ? 1 : lines + 3,
            validator: validator,
            decoration: InputDecoration(labelText: label, helperText: help),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Settings'), actions: [
        FilledButton(onPressed: _save, child: const Text('Save')),
        const SizedBox(width: 16),
      ]),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 48),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: carded([
                  const SectionTitle('Your details (printed on every invoice)'),
                  field('name', 'Your name or business name'),
                  field('address', 'Address', lines: 3),
                  field('email', 'Email'),
                  field('phone', 'Phone'),
                  field('taxId', 'Tax registration number (GST, VAT…)',
                      help: 'Leave empty if you don\'t have one.'),
                  field('payment', 'Payment details',
                      lines: 3, help: 'Bank name, account and IFSC/sort code/IBAN, UPI…'),
                  const SectionTitle('Invoices'),
                  field('title', 'Title', help: 'e.g. TAX INVOICE'),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: field('prefix', 'Number prefix')),
                    const SizedBox(width: 16),
                    SizedBox(
                        width: 120,
                        child: field('digits', 'Digits',
                            validator: (v) => whole(v, min: 1, max: 12))),
                    const SizedBox(width: 16),
                    SizedBox(
                        width: 180,
                        child: field('next', 'Next number',
                            validator: (v) => whole(v, min: 1))),
                  ]),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text('Next invoice: $nextNumber (after you save). Numbers already '
                        'used are skipped, so none is given out twice.',
                        style: Theme.of(context).textTheme.bodySmall),
                  ),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: field('cnPrefix', 'Credit note prefix')),
                    const SizedBox(width: 16),
                    SizedBox(
                        width: 180,
                        child: field('cnNext', 'Next credit note',
                            validator: (v) => whole(v, min: 1))),
                  ]),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text('Next credit note: $nextCredit',
                        style: Theme.of(context).textTheme.bodySmall),
                  ),
                  field('terms', 'Payment terms in days',
                      help: 'Printed as Net 15; the due date is the invoice date plus this.',
                      validator: (v) => whole(v)),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OptionDropdown(
                      controller: t['currency']!,
                      label: 'Currency for new clients',
                      options: commonCurrencies,
                      normalize: (v) => v.toUpperCase(),
                      validateNew: checkCurrencyCode,
                    ),
                  ),
                  field('notes', 'Note under the totals (optional)', lines: 2),
                  const SectionTitle('Signature'),
                  Row(children: [
                    Expanded(
                      child: field('signature', 'Signature image (PNG or JPEG)',
                          help: 'Empty means no signature image on the invoice.'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(onPressed: _pickSignature, child: const Text('Choose…')),
                    TextButton(
                        onPressed: () => setState(() => t['signature']!.text = ''),
                        child: const Text('Clear')),
                  ]),
                  if (sigPath.isNotEmpty && File(sigPath).existsSync())
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        height: 60,
                        padding: const EdgeInsets.all(4),
                        color: Colors.white,
                        child: Image.file(File(sigPath), fit: BoxFit.contain),
                      ),
                    ),
                  const SectionTitle('Timesheet'),
                  field('user', 'Name in the User column',
                      help: 'Empty means your name from above.'),
                  field('activities', 'Activities, separated by commas',
                      help: 'Offered in the Activity column. New ones are added as you log hours.'),
                  PeopleSection(controller: c),
                  const SectionTitle('Files'),
                  Row(children: [
                    Expanded(
                      child: field('outputDir', 'Folder for the files',
                          help: 'Empty means ${c.defaultOutputDir}. '
                              'Files go in <client>/<yyyy-MM> inside it.'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(onPressed: _pickOutputDir, child: const Text('Choose…')),
                  ]),
                  const SectionTitle('Backups'),
                  BackupsSection(controller: c),
                  const SectionTitle('Proton Drive'),
                  field('protonFolder', 'Proton Drive folder',
                      help: 'Starts with /my-files. Missing folders are created on upload.'),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Put files in a folder per client and month, e.g. …/Acevin-Energy/2026-11'),
                    value: monthSubfolder,
                    onChanged: (v) => setState(() => monthSubfolder = v),
                  ),
                  field('cli', 'proton-drive program',
                      help: 'Name on your PATH or full path, e.g. ~/bin/proton-drive'),
                  DropdownButtonFormField<String>(
                    initialValue: strategy,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'When a file with the same name is already there',
                        helperText: 'Files with identical content are always skipped.'),
                    items: const [
                      DropdownMenuItem(
                          value: 'create-new-revision',
                          child: Text('Keep the old one as an earlier version (recommended)')),
                      DropdownMenuItem(value: 'skip', child: Text('Leave the old one, skip')),
                      DropdownMenuItem(value: 'rename', child: Text('Upload under a new name')),
                      DropdownMenuItem(
                          value: 'replace', child: Text('Move the old one to trash')),
                    ],
                    onChanged: (v) => setState(() => strategy = v ?? strategy),
                  ),
                  const SizedBox(height: 16),
                  Row(children: [
                    OutlinedButton.icon(
                      onPressed: checking ? null : _check,
                      icon: const Icon(Icons.cloud_done_outlined),
                      label: const Text('Check connection'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => showSignInDialog(context, c.uploader),
                      child: const Text('Sign in'),
                    ),
                    const SizedBox(width: 16),
                    if (checking)
                      const SizedBox(
                          width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    if (driveStatus != null) Expanded(child: Text(driveStatus!)),
                  ]),
                  const SizedBox(height: 24),
                  Text('Data file: ${c.store.location}',
                      style: Theme.of(context).textTheme.bodySmall),
                ])),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
