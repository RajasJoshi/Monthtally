# Linux packages

The release workflow turns the Linux build into three downloads:

| File | For | Installs to |
| --- | --- | --- |
| `monthtally-<v>-linux-x64.tar.gz` | any distribution, no install | wherever you unpack it |
| `monthtally_<v>_amd64.deb` | Debian, Ubuntu and derivatives | `/opt/monthtally`, `/usr/bin/monthtally` |
| `monthtally-<v>-1-x86_64.pkg.tar.zst` | Arch Linux | `/opt/monthtally`, `/usr/bin/monthtally` |

Both packages add the desktop entry `io.github.rajasjoshi.monthtally.desktop`
and its icon (PNG sizes and SVG under `/usr/share/icons/hicolor`).

- `linux/`: the desktop entry and icons, shared by both packages. The PNGs
  are drawn from the same shapes as the SVG.
- `deb/build-deb.sh <bundle> <version> <out-dir>`: builds the .deb from a
  Linux release bundle with `dpkg-deb`. Its dependencies come from the
  libraries the program links (`dpkg-shlibdeps`), plus `libegl1`, which
  Flutter loads at run time.
- `arch/PKGBUILD`: repackages the Linux tar.gz for Arch (built in an Arch
  container in CI with `makepkg`). It isn't meant for the AUR.

Neither package ships `lib/libdartjni.so`. Flutter puts it in the bundle for
the `jni` package, which only Android uses; it links Java's `libjvm.so` and
the app never loads it. The installed packages are self-tested without it.

To build the packages yourself after `flutter build linux --release`:

```fish
packaging/deb/build-deb.sh build/linux/x64/release/bundle 1.0.0 dist
# On Arch: put the tar.gz next to the PKGBUILD with the linux/ files, then
makepkg -f
```

To check an installed package:

```fish
tool/self_test_installed.sh /usr/bin/monthtally
```
