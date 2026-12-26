#!/usr/bin/env bash
# Builds monthtally_<version>_amd64.deb from a Flutter Linux release bundle.
#
#   packaging/deb/build-deb.sh build/linux/x64/release/bundle 1.0.0 dist
#
# Needs dpkg-deb and dpkg-shlibdeps (package dpkg-dev on Debian and Ubuntu).
set -euo pipefail

if [ $# -ne 3 ]; then
  echo "Usage: $0 <bundle dir> <version> <out dir>" >&2
  exit 64
fi
bundle=$(cd "$1" && pwd)
version=$2
mkdir -p "$3"
outdir=$(cd "$3" && pwd)
here=$(cd "$(dirname "$0")/.." && pwd)   # packaging/

# Change this if you want another name or address in the package.
maintainer=${MONTHTALLY_MAINTAINER:-"Rajas Joshi <RajasJoshi@users.noreply.github.com>"}
app_id=io.github.rajasjoshi.monthtally

work=$(mktemp -d)
root="$work/monthtally_${version}_amd64"

install -d "$root/DEBIAN" "$root/opt/monthtally" "$root/usr/bin"
cp -a "$bundle/." "$root/opt/monthtally/"
# Only Android uses the jni package; its library links Java and is never
# loaded here (see packaging/README.md).
rm -f "$root/opt/monthtally/lib/libdartjni.so"
ln -s /opt/monthtally/monthtally "$root/usr/bin/monthtally"

install -Dm644 "$here/linux/$app_id.desktop" "$root/usr/share/applications/$app_id.desktop"
for dir in "$here"/linux/icons/*x*/; do
  size=$(basename "$dir")
  install -Dm644 "$dir/$app_id.png" "$root/usr/share/icons/hicolor/$size/apps/$app_id.png"
done
install -Dm644 "$here/linux/icons/$app_id.svg" "$root/usr/share/icons/hicolor/scalable/apps/$app_id.svg"
install -Dm644 "$here/deb/copyright" "$root/usr/share/doc/monthtally/copyright"

# Dependencies from the system libraries the program and its libraries link.
# The bundled libraries themselves are searched but need no package.
mkdir -p "$work/shlibs/debian"
touch "$work/shlibs/debian/control"
objects=("$root/opt/monthtally/monthtally")
for so in "$root"/opt/monthtally/lib/*.so; do objects+=("-e$so"); done
shlibs=$(cd "$work/shlibs" && dpkg-shlibdeps -O --ignore-missing-info \
  -l"$root/opt/monthtally/lib" "-e${objects[0]}" "${objects[@]:1}" \
  | sed -n 's/^shlibs:Depends=//p')
# Flutter loads EGL at run time, so dpkg-shlibdeps can't see it.
depends="$shlibs, libegl1"

size=$(du -sk --exclude=DEBIAN "$root" | cut -f1)
cat > "$root/DEBIAN/control" <<CONTROL
Package: monthtally
Version: $version
Architecture: amd64
Maintainer: $maintainer
Installed-Size: $size
Depends: $depends
Section: misc
Priority: optional
Homepage: https://github.com/RajasJoshi/Monthtally
Description: Monthly timesheet to Excel and PDF invoice
 Monthtally keeps your monthly hours per client, makes an Excel timesheet
 and a PDF invoice from them, and uploads both to Proton Drive with
 Proton's proton-drive command-line tool.
CONTROL

deb="$outdir/monthtally_${version}_amd64.deb"
dpkg-deb --root-owner-group --build "$root" "$deb" >/dev/null
echo "$deb"
