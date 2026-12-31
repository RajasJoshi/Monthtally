# Changelog

All notable changes to Monthtally. Versions follow `version:` in
`pubspec.yaml`; a `v<version>` tag builds a draft release.

## 1.4.0 (unreleased)

### Backups
- Each time Monthtally starts, it keeps a dated copy of the data file in a
  `backups` folder next to it, when the data changed. The newest 30 are kept.
  Nothing leaves your computer.
- **Settings > Backups** lists them, with **Back up now**, **Open folder**
  and **Restore**. A restore backs up your current data first, so it can be
  undone; a copy that can't be read or is from a newer version isn't
  restored.

### Upload retry
- Temporary upload errors (network, timeout, Proton server) are tried again
  by themselves after 3, 10 and 30 seconds; after a partial failure only the
  file that failed is sent again. The upload dialog says when it's retrying.
- If it still fails, **Retry upload** on the Timesheet and Invoices pages
  sends the same files again, without making them again. Sign-in, tool,
  folder and full-Drive problems aren't retried.

### Import
- **Invoices > Import old files** brings in old Excel timesheets as hours
  and old invoice PDFs (Zoho Invoice's or Monthtally's) as issued, locked
  records marked Imported, with the PDF kept unchanged. A preview shows
  each file first: pick the client, say who each User name is (you, a
  person, or a new person), leave out rows, and correct the invoice number,
  dates, month, currency and total read from the PDF. A backup is made
  before anything is saved.
- Rows already in Monthtally are skipped, so a month imported twice adds
  nothing. An invoice number already in Monthtally can't be imported again;
  a month that already has an invoice is left unticked until you look.
- Imported invoice numbers are never handed out again; the next invoice
  number doesn't change. Imported invoices get no credit note and the month
  can't be invoiced again. Imported hours and invoices count in Analytics.
- Data format 4 (adds the Imported mark). The first start keeps a copy of
  the old data file ending in `.v3`. Invoice PDF and Excel output are
  unchanged.

### Docs
- README rewritten around every feature, with new screenshots (made-up
  data). New SECURITY.md and CONTRIBUTING.md; issue and PR templates ask
  for made-up data only.

## 1.3.0 (2026-12-28)

### A more modern look
- New theme: the bundled Ubuntu font for the whole app, a calm indigo, flat
  cards with rounded corners, filled rounded fields and pill-shaped buttons,
  in light and dark (follows the system).
- Navigation with the app's mark and filled icons for the page you're on.
- Timesheet: the client and month side by side, the month's invoice state as
  a coloured label, tiles for hours, amount, days worked and rate, and hours
  grouped by day in cards with each day's total.
- Invoices: one card per invoice with a status label (Draft, Issued,
  Uploaded, Cancelled, Credit note) and the amount on the right.
- Clients, Settings and Analytics in cards; friendlier empty pages; dialogs
  with more room between fields.
- The invoice PDF, the Excel timesheet and the data file are unchanged.

### Analytics
- New **Analytics** page, worked out on your computer from your own data
  file (no tracking, nothing sent anywhere): hours, days worked, hours per
  day, what the hours are worth (each person's hours × their rate, in the
  client's currency) and what was invoiced (issued invoices no credit note
  cancelled).
- Hours by type of task (activity), project, client, person and day of the
  week, with each one's share and worth, plus hours per month.
- This month against last month.
- Filters: period (this month, last month, last 3, 6 or 12 months, this
  financial year April to March, all time), client (archived ones too) and
  who.

## 1.2.0 (2026-12-27)

### Dropdowns
- Project, Activity and Currency are dropdowns with an arrow instead of typed
  fields. **Add new…** at the bottom of each adds a value that isn't listed;
  new projects and activities are offered again next time.

### People
- **Settings > People**: add others whose hours you enter, each with an
  hourly rate per client (empty means the client's rate). People with hours
  are archived, not deleted.
- **Who** on Add hours and Fill weekdays picks whose hours they are; the
  timesheet's User column shows that person on each row.
- The invoice stays one "Software Development" line: Qty is all the hours,
  Amount is the sum of each person's hours × their rate, and Rate shows the
  average when rates differ.
- Data format 3. Existing hours stay yours at the client's rate; the first
  start keeps a `.v2` copy of the data file. Issued invoices keep their
  names and rates.

### Timesheet
- Every cell of the Excel timesheet (header, rows and total) is centred
  across and up-down.

## 1.1.0 (2026-12-27)

### Invoice locking
- Invoices start as drafts (the PDF says DRAFT) and are locked when issued:
  a snapshot of everything printed on them is kept, the final files are made
  from it and their SHA-256 is stored.
- Issued invoices can't be made again or deleted; changes to clients, rates,
  your details or hours don't touch them. A warning comes first when you
  change hours in an invoiced month.
- Credit notes (`CN-` series) cancel an issued invoice in full; the month can
  then be invoiced again.
- Numbers are never reused: a used number is skipped, and only the newest
  draft can be discarded (its number goes back).
- Check and restore files: an issued file that is missing or changed is made
  again from the snapshot, byte for byte. Uploads check the files first.
- Data format 2. The first start keeps a copy of the old data file (`.v1`),
  makes uploaded invoices issued and the rest drafts.

### Layout
- Invoice layout measured from INV-000039 and matched to a fraction of a
  point (sizes, colours, positions, signature space), with a layout test.
- Timesheet hours in General format, as in the timesheets used before.

## 1.0.0 (2026-12-27)

First version.

### Timesheet
- Clients (Bill To) with address, currency, hourly rate, line item and their
  own list of projects (add, rename, remove; renaming also renames logged
  hours).
- Month view per client: add hours with project, activity, comment and
  hours; copy an entry to the next working day; fill every weekday at once.

### Excel timesheet and PDF invoice
- `Timesheet_<Month>_<yyyy>.xlsx`: Project, Date, User, Activity, Comment,
  Hours, one row per entry, total hours under Hours.
- `<invoice number>.pdf`: TAX INVOICE layout, Net 15, one Software
  Development line of hours × rate, Sub Total, Total, Balance Due, optional
  signature image. Ubuntu font bundled so ₹ prints everywhere.
- Invoice numbers `INV-` + 6 digits, carrying on from a number you set.

### Proton Drive
- Uploads both files with Proton's `proton-drive` CLI (0.8.0 or newer,
  checked against 0.9.0) into `/my-files/Invoices/<client>/<yyyy-MM>`.
- Browser sign-in through the CLI; the app never sees your password.
- Checks the CLI version at start-up and before uploading. All CLI
  arguments and output parsing live in `proton_cli_protocol.dart`.

### Records
- Never deletes invoices, invoice files or past months' hours. Remaking a
  month keeps the old files in `superseded/`. Clients with records are
  archived, not deleted.
- One JSON data file, written safely with a `.bak` copy; refuses to save
  over a file it couldn't read.
- Copies data from the app's earlier name (`invoice_app`) on first start.

### Project
- GitHub Actions: analyze, then every test on Linux, macOS and Windows on
  pull requests and `main`.
- Builds for Linux, macOS and Windows, each unpacked and self-tested on its
  own system (`MONTHTALLY_SELF_TEST`), with a CycloneDX SBOM per build, in a
  draft release on a `v*` tag.
- Linux packages: a .deb (Debian, Ubuntu) and an Arch package, each with a
  menu entry and an app icon, installed and self-tested in CI.
- Checkout pinned to a version that handles SHA-256 repositories.
