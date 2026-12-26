#!/usr/bin/env bash
# Gathers what PKGBUILD needs into one folder.
#
#   packaging/arch/prepare.sh <linux tar.gz> <version> <build dir>
set -euo pipefail
if [ $# -ne 3 ]; then
  echo "Usage: $0 <linux tar.gz> <version> <build dir>" >&2
  exit 64
fi
tarball=$1
version=$2
here=$(cd "$(dirname "$0")/.." && pwd)   # packaging/
mkdir -p "$3"
dest=$(cd "$3" && pwd)
cp "$here/arch/PKGBUILD" "$dest/"
sed -i "s/^pkgver=.*/pkgver=$version/" "$dest/PKGBUILD"
cp "$tarball" "$dest/monthtally-$version-linux-x64.tar.gz"
cp "$here/linux/io.github.rajasjoshi.monthtally.desktop" "$dest/"
tar -C "$here/linux" -cf "$dest/icons.tar" icons
echo "$dest"
