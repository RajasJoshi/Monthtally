import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Linux packages (packaging/) and the app have to agree on these names.
void main() {
  const appId = 'io.github.rajasjoshi.monthtally';

  test('the desktop entry starts the installed program with the app icon', () {
    final entry = File('packaging/linux/$appId.desktop').readAsLinesSync();
    expect(entry, containsAll(['Exec=monthtally', 'Icon=$appId', 'StartupWMClass=monthtally']));
    expect(File('linux/CMakeLists.txt').readAsStringSync(), contains('set(APPLICATION_ID "$appId")'));
    expect(File('linux/CMakeLists.txt').readAsStringSync(), contains('set(BINARY_NAME "monthtally")'));
  });

  test('an icon for every usual size, plus the SVG', () {
    for (final s in [16, 24, 32, 48, 64, 128, 256, 512]) {
      final f = File('packaging/linux/icons/${s}x$s/$appId.png');
      expect(f.existsSync(), isTrue, reason: f.path);
      // PNG signature, then width and height in the IHDR chunk.
      final b = f.readAsBytesSync();
      expect(b.sublist(1, 4), 'PNG'.codeUnits);
      expect((b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19], s);
    }
    expect(File('packaging/linux/icons/$appId.svg').readAsStringSync(), startsWith('<svg'));
  });

  test('the PKGBUILD has a version line the release can set', () {
    final pkgbuild = File('packaging/arch/PKGBUILD').readAsStringSync();
    expect(RegExp(r'^pkgver=', multiLine: true).allMatches(pkgbuild), hasLength(1));
    expect(pkgbuild, contains("pkgname=monthtally"));
    expect(pkgbuild, contains('libdartjni.so'));
  });
}
