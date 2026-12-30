## What changes

Before:

After:

## Checks

- [ ] `flutter analyze` and `flutter test` pass
- [ ] Self-test passes on a release build (`dart run tool/smoke_test.dart <build folder>`) if the change touches start-up, fonts or packaging
- [ ] Invoice layout unchanged, or the change is intended (PDF and Excel checked by eye)
- [ ] Data file still opens; a format change bumps `formatVersion` and reads old files
- [ ] CHANGELOG.md updated
- [ ] Screenshots, if any, use made-up data only
