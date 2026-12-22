#!/bin/sh
# vaiop-poulsback/build.sh [OUT_DIR]: vaiop-poulsback_VERSION_all.deb
# (VERSION ends in ~deb12: the apt repository files it under bookworm)
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
VERSION=${VERSION:-0.1~deb12}
OUT=$(mkdir -p "${1:-$HERE/out}" && cd "${1:-$HERE/out}" && pwd)
B=$(mktemp -d)
trap 'rm -rf "$B"' EXIT
cp -a "$HERE/root/." "$B/"
mkdir -p "$B/DEBIAN" "$B/usr/share/doc/vaiop-poulsback"
sed "s/@VERSION@/$VERSION/" "$HERE/debian/control" > "$B/DEBIAN/control"
install -m 644 "$HERE/debian/conffiles" "$B/DEBIAN/"
install -m 755 "$HERE/debian/postinst" "$B/DEBIAN/"
chmod -R go-w "$B"
dpkg-deb --root-owner-group -Zxz --build "$B" "$OUT/vaiop-poulsback_${VERSION}_all.deb" >/dev/null
echo "$OUT/vaiop-poulsback_${VERSION}_all.deb"
