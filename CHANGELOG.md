# Changelog

All notable changes to Monthtally. Versions follow `version:` in
`pubspec.yaml`; a `v<version>` tag builds a draft release.

## 1.0.0 (unreleased)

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
- Invoice layout measured from INV-000039 and matched to a fraction of a
  point (sizes, colours, positions, signature space), with a layout test.
- Timesheet hours in General format, as in the timesheets used before.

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
