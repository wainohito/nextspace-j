#!/bin/sh
# vaiop-tuning/build.sh [OUT_DIR]: vaiop-tuning_VERSION_all.deb
# (VERSION ends in ~deb12: the apt repository files it under bookworm)
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
VERSION=${VERSION:-0.5~deb12}
OUT=$(mkdir -p "${1:-$HERE/out}" && cd "${1:-$HERE/out}" && pwd)
B=$(mktemp -d)
trap 'rm -rf "$B"' EXIT
cp -a "$HERE/root/." "$B/"
mkdir -p "$B/DEBIAN" "$B/usr/share/doc/vaiop-tuning"
sed "s/@VERSION@/$VERSION/" "$HERE/debian/control" > "$B/DEBIAN/control"
install -m 755 "$HERE/debian/postinst" "$HERE/debian/prerm" "$B/DEBIAN/"
install -m 644 "$HERE/debian/triggers" "$B/DEBIAN/"
chmod -R go-w "$B"
dpkg-deb --root-owner-group -Zxz --build "$B" "$OUT/vaiop-tuning_${VERSION}_all.deb" >/dev/null
echo "$OUT/vaiop-tuning_${VERSION}_all.deb"
