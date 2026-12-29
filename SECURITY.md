# Security

## Supported versions

Only the newest release gets fixes. Monthtally is a small single-user desktop
app, so a fix ships as a new release rather than a backport.

| Version | Supported |
| --- | --- |
| Newest release | Yes |
| Anything older | No: update to the newest release |

## Reporting a problem

Please don't report a security problem in an issue or a pull request.

This is a private repository, and GitHub's private vulnerability reporting
and security advisories are only available for public ones. Instead, tell
the owner privately, using the contact you already have for them (not an
issue, a pull request or a comment).

- Describe what you found, how to reproduce it and which version and system
  you used. Leave out real client names, invoices and data files; made-up
  data is enough.

You'll get an answer as soon as the owner can look at it, and the fix is
noted in [CHANGELOG.md](CHANGELOG.md) once it's released.

## What Monthtally keeps and sends

- **Data:** one JSON file on your computer (`monthtally_data.json` in the
  app's support folder; Settings shows where), with your details, clients,
  hours, rates and invoice records, plus a `.bak` of the previous save and up
  to 30 dated copies in a `backups` folder next to it. Nothing is encrypted
  by the app: it relies on your account and disk encryption, like your other
  files.
- **Files:** the Excel timesheets and PDF invoices in the folder you choose
  (by default `Documents/Invoices`). Issued invoices are kept with the SHA-256
  of their files, so a changed file is noticed.
- **Network:** the app itself makes no network connections and has no
  tracking or telemetry. Uploads run Proton's official `proton-drive`
  command-line tool, which talks to Proton Drive. Monthtally passes it only
  the files to upload and the folder; it never sees your Proton password,
  and the sign-in session is kept by `proton-drive` in your system keychain
  (libsecret, macOS Keychain or Windows Credential Manager).
- **Programs it runs:** `proton-drive` (the path set in Settings) and your
  system's file opener (`xdg-open`, `open` or `explorer`) when you open a
  file or folder.
- **Builds:** each release has `SHA256SUMS` and a CycloneDX SBOM per
  download. Check a download against `SHA256SUMS` before installing it. The
  macOS and Windows builds aren't code-signed.
