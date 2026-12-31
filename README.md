# Monthtally

Log your hours through the month; at the end of it, Monthtally makes the
Excel timesheet and the PDF invoice from the same hours and files both in
Proton Drive. A desktop app for Linux, macOS and Windows.

![The Timesheet page for November 2026](docs/screenshots/timesheet.png)

## What it does

- **Timesheet:** log hours per client and month, by project, activity and
  person, with dropdowns for what you used before. Hours are grouped by day,
  with the month's hours, amount and rate on top.
- **Excel timesheet** (`Timesheet_November_2026.xlsx`): one sheet with
  Project, Date, User, Activity, Comment and Hours, one row per entry, the
  total under Hours, every cell centred.
- **PDF invoice** (`INV-000040.pdf`): TAX INVOICE, your address, Invoice
  Date, Terms (Net 15) and Due Date, Bill To, the subject "Software
  Development work done for November 2026", one line for all hours, Sub
  Total, Total, Balance Due and your signature.
- **Invoice locking:** drafts until you issue them; issued invoices are
  locked, kept with a SHA-256 of their files, and corrected only by a credit
  note.
- **People:** enter other people's hours, each at their own rate per client,
  on the same one-line invoice.
- **Analytics:** where your hours went, by type of task, project, client,
  person and month, from your own data only.
- **Proton Drive:** uploads both files with Proton's official
  `proton-drive` command-line tool, retries by itself when the network
  hiccups, and offers **Retry upload** when it still fails.
- **Backups:** a dated copy of your data file each time the app starts, the
  newest 30 kept, on your computer only, with Restore in Settings.
- **Import:** bring in old Excel timesheets as hours and old invoice PDFs
  (from Zoho Invoice, say) as locked records, after a preview where you can
  fix anything read wrongly. They count in Analytics.

Everything stays on your computer: one data file, no server, no account
other than your Proton one, no tracking.

| | |
|---|---|
| ![Adding hours](docs/screenshots/add-hours.png) | ![Project, Activity and Who are dropdowns](docs/screenshots/dropdowns.png) |
| ![Making the draft invoice](docs/screenshots/make-invoice.png) | ![Invoices: drafts, issued, uploaded, a credit note and a failed upload](docs/screenshots/invoices.png) |
| ![Retry upload after a failed upload](docs/screenshots/upload-retry.png) | ![Analytics](docs/screenshots/analytics.png) |
| ![A client and its projects](docs/screenshots/client.png) | ![Settings: People, each with a rate per client](docs/screenshots/people.png) |
| ![Settings: Backups, with Restore](docs/screenshots/backups.png) | ![Dark mode](docs/screenshots/timesheet-dark.png) |
| ![The PDF invoice](docs/screenshots/invoice-pdf.png) | ![The Excel timesheet](docs/screenshots/timesheet-xlsx.png) |
| ![Importing an old timesheet and invoice](docs/screenshots/import.png) | |

The screenshots use made-up sample data.

## Contents

- [Install](#install)
- [Build and run](#build-and-run)
- [First-time setup](#first-time-setup)
- [Each month](#each-month)
- [Analytics](#analytics)
- [Invoice locking](#invoice-locking)
- [Keeping records](#keeping-records)
- [Backups](#backups)
- [Importing old timesheets and invoices](#importing-old-timesheets-and-invoices)
- [Where your data is](#where-your-data-is)
- [Proton Drive CLI](#proton-drive-cli)
- [Tests](#tests)
- [CI and releases](#ci-and-releases)
- [Code layout](#code-layout)
- [Security and contributing](#security-and-contributing)

## Install

A release has these downloads:

| System | Download | Install |
| --- | --- | --- |
| Arch Linux | `monthtally-<v>-1-x86_64.pkg.tar.zst` | `sudo pacman -U monthtally-<v>-1-x86_64.pkg.tar.zst` |
| Debian, Ubuntu | `monthtally_<v>_amd64.deb` | `sudo apt install ./monthtally_<v>_amd64.deb` |
| Any Linux | `monthtally-<v>-linux-x64.tar.gz` | unpack anywhere and run `monthtally` |
| macOS | `monthtally-<v>-macos.zip` | unzip, move `monthtally.app` to Applications |
| Windows | `monthtally-<v>-windows-x64.zip` | unzip anywhere and run `monthtally.exe` |

The .deb and Arch packages install the app in `/opt/monthtally`, the
`monthtally` command, a menu entry and the icon. Check a download against
`SHA256SUMS` first:

```fish
sha256sum -c SHA256SUMS --ignore-missing
```

See [packaging/README.md](packaging/README.md) for how the packages are made.

## Build and run

You need Flutter 3.50 or newer (stable). On Arch Linux, the Linux desktop
build also needs `clang cmake ninja pkgconf gtk3`.

```fish
flutter pub get
flutter run -d linux            # or: -d macos, -d windows
flutter build linux --release   # app in build/linux/x64/release/bundle/
```

Desktop apps are built on the system they run on: build the macOS app on a
Mac and the Windows app on Windows, or let the release workflow build all
three (see CI and releases). On macOS the app is not sandboxed (see
`macos/Runner/*.entitlements`), because it runs `proton-drive` and writes to
the folder you choose.

## First-time setup

1. **Settings > Your details**: your name and address (printed top right
   on the invoice). Email, phone, tax ID and payment details are optional and
   only printed when filled in.
2. **Settings > Invoices**: set **Next number** to `40` so numbering carries
   on from INV-000039. Prefix `INV-` and 6 digits are the defaults. Payment
   terms default to 15 days (Net 15).
3. **Settings > Signature**: choose a PNG or JPEG of your signature. Leave it
   empty for no signature image. A transparent PNG looks best.
4. **Settings > Timesheet**: the name for the User column (empty means your
   name from step 1) and your activities (default: Development, Support,
   Meeting).
5. **Settings > People** (optional): add anyone else whose hours you enter,
   with their hourly rate for each client. An empty rate means the client's
   rate. You don't add yourself: your hours are billed at the client's rate.
   A person with hours is archived, not deleted.
6. **Clients**: add who you bill (the Bill To block): name, address,
   currency `INR`, hourly rate and the line item (default "Software
   Development"). Under **Projects**, add the projects you log hours against
   (e.g. Smartflower, DTW, Acevin). You can rename or remove them later:
   renaming also renames the hours already logged under that project, and
   removing one only takes it out of the Project dropdown. The invoice is always
   one line for all projects. Tax % stays 0 unless you charge GST; a tax line
   only appears when it isn't 0.
7. **Proton Drive**: download `proton-drive` from
   <https://proton.me/download/drive/cli/index.html>, make it executable
   (`chmod +x proton-drive`) and put it on your PATH, or enter its full path in
   **Settings > Proton Drive**. Then press **Check connection**, and **Sign
   in** if asked: your browser opens Proton's own sign-in page, and the
   session is kept in your system keychain (libsecret on Linux, Keychain on
   macOS, Credential Manager on Windows). The app never sees your password.

## Each month

1. **Timesheet** page: pick the client and month, then **Add hours** for
   each piece of work (project, activity, comment, hours). Once you have
   added people, **Who** picks whose hours they are; it starts on whoever
   you logged last. The copy icon on a
   row copies it to the next working day, and **Fill weekdays** adds the same
   entry on every Monday to Friday that has no hours yet (for the person
   picked). Project, Activity and Currency are dropdowns: pick from the
   list, or choose **Add new…** at the bottom to type one that isn't there.
   A new project or activity is offered again next time.
2. **Make draft invoice**: check the invoice number and date (today, but
   never before the month's last day; you can change it), and the app writes
   both files. The PDF says DRAFT. Fix anything and press **Make draft
   again** as often as you like; the draft keeps its number.
3. **Issue**: this locks the invoice (see below) and writes the final files
   without DRAFT.
4. **Upload to Proton Drive**. Both files go to
   `/my-files/Invoices/<client>/<yyyy-MM>`, and missing folders are created.
   Only issued invoices are uploaded. A temporary error (network, timeout,
   Proton server) is tried again by itself after 3, 10 and 30 seconds, and
   after a partial failure only the file that failed is sent again. If it
   still fails, **Retry upload** (on the Timesheet and Invoices pages) sends
   the same files again; nothing is made again. Sign-in problems, a missing
   or old `proton-drive`, a full Drive or a wrong folder aren't retried,
   because another try can't fix them.

## Analytics

The **Analytics** page shows where your hours went, from your own data file
only; nothing is tracked or sent anywhere.

- **Totals:** hours, days worked, hours per day worked, what the hours are
  worth (each person's hours × their rate for the client, in its currency)
  and what was invoiced (issued invoices that no credit note cancelled).
- **Breakdowns:** hours by type of task (activity), project, client, person
  and day of the week, each with a bar, its share and its worth; hours per
  month as a chart; this month against last month.
- **Filters:** period (this month, last month, last 3, 6 or 12 months, this
  financial year April to March, all time), client and who.

## Invoice locking

Once issued, an invoice can't change:

- **Snapshot:** issuing copies everything printed on it into the data file:
  your details, the client as it is then, every time entry, the totals, the
  number and dates, the notes and the signature image. The PDF and the
  timesheet are made from that snapshot, so changing the client, the rate,
  your address or the hours later leaves the issued invoice as it was.
- **File check:** the SHA-256 of both files is stored. Before an upload the
  app checks them; if one is missing or was changed, **Check and restore
  files** (Invoices page) makes it again from the snapshot, byte for byte, and
  moves the changed one to `superseded/`.
- **Hours in an invoiced month:** you can still change them, but the app says
  first that the issued invoice stays as it is, and the Timesheet page shows
  the difference.
- **Corrections:** an issued invoice is never deleted or made again. **Make a
  credit note** (Invoices page) cancels it in full with a credit note from its
  own series (`CN-000001`, next number in Settings), issued and locked
  straight away. The month can then get a new invoice with the next number.
- **Numbers:** a number is given out once. A draft keeps its number; only the
  newest draft can be discarded, which gives its number back, so the series
  has no gaps. A number already used is skipped even if the next number in
  Settings is set back.

Invoices made before locking (data format 1): the first start of this
version keeps a copy of the data file (ending in `.v1`), makes invoices you
had uploaded issued (marked "before locking", with a snapshot from your data
at that time and the hashes of their files as they are), and makes the
others drafts that keep their numbers.

## Defaults I chose

| What | Default | Where to change |
|---|---|---|
| Invoice number | `INV-` + 6 digits, one running count | Settings > Invoices |
| Invoice date | today, but not before the month's last day | the Make dialog |
| Due date | invoice date + 15 days, printed as "Net 15" | Settings > Invoices |
| Period | one calendar month per client | |
| Line item | "Software Development", subject "... work done for Month yyyy" | Clients |
| Other people's hours | on the same one line; each person at their own rate for the client | Settings > People |
| Currency | INR, with Indian digit grouping (1,00,000.00) | Clients |
| Dates on the invoice | dd/MM/yyyy | |
| Local files | `<Documents>/Invoices/<client>/<yyyy-MM>/` | Settings > Files |
| Proton Drive folder | `/my-files/Invoices/<client>/<yyyy-MM>` | Settings > Proton Drive |
| Same name already in Proton Drive | keep the old file as an earlier version | Settings > Proton Drive |
| Font | Ubuntu (bundled, so ₹ prints everywhere) | |

The timesheet cells hold plain numbers and dates, not formulas, so every
viewer shows the same total as the invoice. Hours use Excel's General
format, so they read 0.5, 2 and 105, and every cell is centred.

When people on an invoice have different rates, the one line still shows
all the hours: Qty is the total hours, Amount is the exact sum of each
person's hours × their rate, and Rate shows the average (Amount ÷ hours, to
two decimals). The Timesheet page shows each person's hours and rate under
the total. When everyone has the same rate, the line reads hours × rate as
before.

The invoice copies the layout of an earlier Zoho invoice (INV-000039)
measured point by point: page margins, font sizes, colours, the table, the
totals and the signature block, without Zoho's footer. The signature image
gets the same 146.25 x 80.25 pt space (195 x 107 px at 96 dpi); other
images are scaled to fit it.

## Keeping records

The app never deletes an invoice, a timesheet file or a past month's hours,
and it has no automatic clean-up:

- **Invoices:** every issued invoice and credit note stays on the Invoices
  page and in the data file, locked (see Invoice locking). Invoice numbers
  are never handed out again.
- **Files:** making a draft again, or discarding it, moves the old PDF and
  Excel file to `superseded/<date_time>/` instead of overwriting them.
- **People:** a person with hours is archived, not deleted, and keeps their
  rates. Issued invoices keep the names and rates they were issued with.
- **Clients:** a client with hours or invoices is archived, not deleted. It
  leaves the timesheet and the client list (Clients > Show archived brings it
  back), and its hours, invoices and files stay. Only a client with no hours
  and no invoices can be deleted.
- **Hours:** you can still edit or delete a single entry yourself; the app
  never removes any on its own.

**The Proton Drive copy is your archive.** Upload each month's files, and
keep them in Proton Drive for as long as the tax rules require (your CA can
say how many years). Proton keeps earlier versions of a file when you upload
a corrected one.

## Backups

Each time Monthtally starts, it copies the data file into a `backups`
folder next to it, as `monthtally_data_<yyyy-MM-dd>_<HHmmss>.json`, unless
nothing changed since the newest copy. The newest 30 copies are kept and
older ones removed. Backups stay on your computer; nothing is uploaded.

**Settings > Backups** shows the folder and the newest copies, with **Back
up now**, **Open folder** and **Restore**. Restoring puts that copy back as
your data file and loads it; your data as it was is backed up first, so a
restore can be undone the same way. A copy that can't be read, or that a
newer version of Monthtally wrote, isn't restored.

The backups protect against a mistake or a damaged data file, not against
losing the computer: your invoices and timesheets are in Proton Drive, and
you can copy the `backups` folder anywhere you like.

## Importing old timesheets and invoices

**Invoices > Import old files** takes old Excel timesheets (`.xlsx`) and
old invoice PDFs, several at a time. Nothing is saved until you press
**Import** in the preview, and a backup of your data is made first.

**Timesheets** in the same layout as Monthtally's (Project, Date, User,
Activity, Comment, Hours, in any order; Name, Task, Description or Hrs also
work, with the header in any of the first ten rows) come in as hours. The
preview shows each file's rows and months and lets you:

- pick the client (guessed from the projects),
- say who each name in the User column is: you, one of your people, or a
  new person (billed at the client's rate until you set theirs),
- untick rows to leave out.

Dates can be date cells or text such as `03/11/2026` (day first) or
`3 Nov 2026`; hours can be `7.5` or `7:30`. Rows with no date, like the
total, are skipped. New projects and activities join your lists. A row that
is already in Monthtally (same client, date, person, project, activity,
comment and hours) is skipped, so importing a month twice adds nothing.

**Invoices** are kept as they are, not made again. Monthtally reads the
number, invoice and due dates, Bill To, the month from the subject, the
total and currency, and the hours, and shows them in the preview to check
and correct. The PDF is copied unchanged to
`<invoices folder>/<client>/<yyyy-MM>/<number>.pdf` (a different file
already there is kept, and the copy gets "(imported)" in its name). The
record is issued, locked and marked **Imported**: it has no credit note and
can't be made again, its number is never handed out again, and the month
can't get a new invoice. Your next invoice number doesn't change. An
invoice number that is already in Monthtally can't be imported twice, and
a month that already has an invoice is left unticked until you look.

Imported hours and invoices count in Analytics like any others. Imported
invoices can be uploaded to Proton Drive (the PDF only). To undo an import,
restore the backup made just before it (Settings > Backups).

The reader works on text PDFs such as Zoho Invoice's and Monthtally's own;
for a scanned PDF it takes the number from the file name and leaves the rest
for you to fill in.

## Where your data is

One JSON file, `monthtally_data.json`, in the app's support folder. Settings
shows the exact path:

- **Linux:** `~/.local/share/io.github.rajasjoshi.monthtally/`
- **macOS:** `~/Library/Application Support/io.github.rajasjoshi.monthtally/`
- **Windows:** `%APPDATA%\io.github.rajasjoshi\monthtally\`

Each save writes a temporary file and renames it, and the previous version is
kept as `monthtally_data.json.bak`. If the file can't be read, the app says
so and won't save over it; restore a backup from Settings > Backups instead.
Dated backups are in the `backups` folder next to the data file (see
Backups).

**Moving from the old name.** Before it was called Monthtally, the app kept
`invoice_app_data.json` in a folder named after `invoice_app` (`invoiceApp` on
macOS). On the first start, Monthtally copies that file to the new place and
name, says so in a banner, and leaves the old file where it was. Your invoice
files in `Documents/Invoices` stay where they are.

**Format changes.** When a new version changes the data file's format, the
first start keeps a copy of the old file next to it, ending in `.v1`, `.v2`
and so on. Format 3 added people; nothing in older data changes, and all
existing hours stay yours. Format 4 added the Imported mark on invoices; nothing in
older data changes.

## Proton Drive CLI

The app needs `proton-drive` **0.8.0 or newer** and was checked against
**0.9.0** (5 Oct 2026), the latest release on Proton's download page on
26 Dec 2026. At start-up it runs `proton-drive version`. If the program is
missing or too old, a banner says so, with the download page; making
invoices still works, only uploading waits. Settings > Check connection runs
the same check, and the upload checks it too.

Everything the app sends to the CLI and every piece of output it reads is in
one file, `lib/src/upload/proton_cli_protocol.dart`, with its own tests
(`test/proton_cli_protocol_test.dart`). When Proton changes the CLI, that is
the file to update. The commands it uses:

```
proton-drive version
proton-drive auth login --json
proton-drive filesystem info <folder> --json
proton-drive filesystem create-folder <parent> <name> --json
proton-drive filesystem upload --json --file-conflict-strategy create-new-revision \
    --folder-conflict-strategy merge --skip-thumbnails <xlsx> <pdf> <folder>
```

What changed in the CLI so far, from its source (github.com/ProtonDriveApps/sdk,
`cli/`) for releases 0.7.0, 0.8.0 and 0.9.0:

- **0.8.0** removed `--conflict-strategy`, the flag in Proton's June 2026
  blog post. Uploads now use `--file-conflict-strategy` and
  `--folder-conflict-strategy`.
- **0.8.0** added the `version` command, which is why 0.8.0 is the minimum.
- **Up to 0.8.0** an upload failure's `error` in the JSON summary is an
  object (often empty); from **0.9.0** it is a message. The app reads both.

Files whose content is already in Proton Drive are skipped by the CLI.

The upload sits behind one small interface, `DriveUploader`
(`lib/src/upload/uploader.dart`). When the Proton Drive SDK lets third-party
apps sign in, an SDK class can implement it and nothing else changes.

## Tests

```fish
flutter analyze
flutter test
```

The tests cover the money and date rules, invoice numbering, the data file,
the Excel layout (read back cell by cell, including that every cell is
centred), the PDF (text checked with `pdftotext` when it's installed),
keeping records, the controller, the screens, the CLI's arguments and output
(including older releases' output), the Proton uploader against a fake
`proton-drive` (so no account is needed), upload retries, backups and
restore, people and their rates, analytics, importing old timesheets and
invoice PDFs (made at test time, never real ones), the move from the app's old data
folder, the build self-test, the SBOM, the package names, the invoice layout
against INV-000039 and invoice locking (drafts, issuing, credit notes,
numbers, file checks, moving old data).

Set `MONTHTALLY_REQUIRE_PDFTOTEXT=1` to make a missing `pdftotext` fail the
run instead of skipping the PDF text checks (CI does this).
`MONTHTALLY_PDFTOTEXT` can point at the program if it isn't on PATH.

### Self-test of a built app

A built or installed app checks itself when started with `MONTHTALLY_SELF_TEST` set to an
empty folder: it loads its bundled fonts, logs made-up hours, writes and
reads back a timesheet, an invoice (also with the import reader) and its
data file, opens its window and
draws a frame, writes `self-test.json` and exits (0 if every check passed).
Everything stays inside that folder and nothing is uploaded.

```fish
flutter build linux --release
dart run tool/smoke_test.dart build/linux/x64/release/bundle
tool/self_test_installed.sh /usr/bin/monthtally   # an installed package
```

## CI and releases

Three GitHub Actions workflows are in `.github/workflows/`:

- **ci.yml** runs `flutter analyze`, then every test on Linux, macOS and
  Windows, on every pull request and on pushes to `main`.
- **build.yml** builds the app on Linux, macOS and Windows, packages it,
  unpacks the package and runs the self-test from it on that system, and
  makes a CycloneDX SBOM for it. On Linux it also builds the .deb (installed
  with apt and self-tested on Ubuntu) and the Arch package (built with
  `makepkg`, installed with pacman and self-tested in an Arch container). You can run it by hand from the Actions tab
  to try the builds without making a release.
- **release.yml** runs when you push a tag like `v1.0.0`. It checks that the
  tag matches `version:` in `pubspec.yaml`, runs ci.yml and build.yml, and
  attaches the five downloads, their SBOMs and `SHA256SUMS` to a **draft**
  release. Nothing is public until you press Publish on the draft.

The checkout step is pinned to `actions/checkout` v7.0.1 by commit, because
this repository uses SHA-256 object names and `actions/checkout@v4` can't
fetch them. The draft release is made with the `gh` command on the runner.

### SBOMs

Each download gets an SBOM next to it with the same name ending in
`.cdx.json` (CycloneDX 1.6), made by `tool/sbom.dart`. It lists the Dart packages the app ships (dev-only
packages left out) with their pub.dev SHA-256, the Flutter framework, engine
and Dart SDK versions it was built with, the bundled fonts, and every file in
the package with its SHA-256. System libraries the app loads at run time,
such as GTK on Linux, come from your computer and aren't listed.

The macOS and Windows builds aren't signed, so macOS asks you to confirm the
first launch (right-click > Open) and Windows SmartScreen shows a warning.

## Code layout

```
lib/main.dart                       start-up, fonts, data file location
lib/src/migrate.dart                copies data from the app's old name on first start
lib/src/models.dart                 settings, clients, time entries, invoices
lib/src/billing.dart                totals, numbering, dates, file names
lib/src/locking.dart                snapshots, file hashes, moving old data
lib/src/analytics.dart              numbers for the Analytics page
lib/src/backups.dart                dated local backups of the data file, restore
lib/src/import/                     old timesheets (.xlsx) and invoice PDFs: reading
                                    (pdf_text.dart is a small PDF text reader), matching
lib/src/store.dart                  JSON data file
lib/src/app_controller.dart         make files, upload, save
lib/src/export/timesheet_xlsx.dart  Excel timesheet
lib/src/export/invoice_pdf.dart     PDF invoice
lib/src/upload/uploader.dart        DriveUploader interface
lib/src/upload/proton_cli_protocol.dart  every proton-drive argument and output format
lib/src/upload/proton_drive_cli.dart     runs proton-drive
lib/src/self_test.dart              self-test of a built app (MONTHTALLY_SELF_TEST)
tool/smoke_test.dart                runs a built app's self-test
tool/sbom.dart                      CycloneDX SBOM for a build
tool/self_test_installed.sh         self-test of an installed package
packaging/                          .deb, Arch package, desktop entry, icon
.github/workflows/                  CI (tests), build (self-test, SBOM), release (on a tag)
lib/src/ui/                         screens (theme.dart: the look; people_section.dart and
                                    backups_section.dart: parts of Settings)
assets/fonts/                       Ubuntu font (Ubuntu Font Licence 1.0)
docs/screenshots/                   README pictures (made-up data)
```

## Security and contributing

- [SECURITY.md](SECURITY.md): what the app keeps and sends, and how to
  report a security problem privately.
- [CONTRIBUTING.md](CONTRIBUTING.md): branches, tests and how a release is
  made.

## Licence

None: this is a private repository and all rights are reserved. The bundled
Ubuntu font has its own licence, in `assets/fonts/UBUNTU-FONT-LICENCE.txt`.
