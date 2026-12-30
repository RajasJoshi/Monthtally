# Contributing

Monthtally is a private project. These are the house rules for changes to
it.

## Branches and pull requests

- Work on a branch named `feature/<name>` (or `release/<version>` for a
  release), made from an up-to-date `main`.
- Open a pull request into `main`. The template asks for a short Before and
  After and a few checks.
- Feature branches are kept after merging.

```fish
git switch main; and git pull
git switch -c feature/<name>
# ... change, test, commit ...
git push -u origin feature/<name>
gh pr create --base main --fill
```

## Before you open the pull request

```fish
flutter analyze
MONTHTALLY_REQUIRE_PDFTOTEXT=1 flutter test
```

- **Tests:** add or update tests for what you changed. `pdftotext` (from
  poppler) is needed for the PDF text checks.
- **Invoice and timesheet:** the PDF and Excel output must stay the same
  unless the change is meant to alter them. Issued invoices are re-made from
  their snapshot and checked against their stored SHA-256, so a layout change
  also bumps `invoiceLayoutVersion` in `lib/src/locking.dart`.
- **Data file:** a change to what's saved bumps `AppData.formatVersion`, reads
  every older format, and keeps a copy of the old file on first start.
- **Start-up, fonts or packaging:** run the self-test on a release build:
  `flutter build linux --release` then
  `dart run tool/smoke_test.dart build/linux/x64/release/bundle`.
- **Changelog:** add a line under the newest `(unreleased)` section of
  [CHANGELOG.md](CHANGELOG.md).
- **Screenshots:** pictures in `docs/screenshots` use made-up data only.
  Never commit real client names, invoices, data files or the signature
  image.

## Making a release

1. On a `release/<version>` branch, set `version:` in `pubspec.yaml` (for
   example `1.4.0+5`) and change the changelog's `(unreleased)` heading to the
   date. Open a pull request and merge it.
2. Tag `main` and push the tag:

   ```fish
   git switch main; and git pull
   git tag v1.4.0
   git push origin v1.4.0
   ```

3. The release workflow checks that the tag matches `pubspec.yaml`, runs the
   tests and every build with its self-test, and makes a **draft** release
   with the downloads, their SBOMs and `SHA256SUMS`. Check it, then press
   Publish.

## Security problems

See [SECURITY.md](SECURITY.md): please report them privately, not in an
issue.
