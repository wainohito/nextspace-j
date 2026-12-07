#!/bin/bash
#
# Build Inspectan (tamper detection, its own repository) for NEXTSPACE-J:
#
#   Packaging/deb/build-inspectan.sh SRC_DIR OUTPUT_DIR
#
# SRC_DIR is the Inspectan source (a checkout or an unpacked release tag).
# Makes two packages in OUTPUT_DIR:
#
#   inspectan          the scan service, the session agent and the CLI,
#                      version X~debNN (like whitegate); its Recommends
#                      prefers inspectan-gnustep to the GTK GUI
#   inspectan-gnustep  Inspectan.app in /Applications, linked against the
#                      GNUstep of this system (NEXTSPACE-J's), version
#                      X+gsABI~debNN: ABI is the libgnustep-base soname
#                      version (e.g. 1.31), so a NEXTSPACE-J with a new
#                      GNUstep gets a newer inspectan-gnustep
#
# Environment:
#   NSJ_GNUSTEP_DEPENDS  extra Depends of inspectan-gnustep on NEXTSPACE-J
#                        (build-debs.sh: nextspace-j-core and the GNUstep ABI
#                        it provides; empty for install.sh, whose NEXTSPACE-J
#                        is not a package)
#   GS_ABI               the libgnustep-base soname version to build for
#                        (default: the one ldconfig knows)
# Needs Debian 13 (rustc >= 1.85) and the network (crates.io); uses sudo
# for the build dependencies.
set -e

SRC=$1
OUT=$2
[ -d "$SRC/debian" ] && [ -d "$SRC/gnustep/debian" ] && [ -n "$OUT" ] ||
  { echo "usage: $0 INSPECTAN_SRC_DIR OUTPUT_DIR" >&2; exit 1; }
SRC=$(cd "$SRC" && pwd)
OUT=$(mkdir -p "$OUT" && cd "$OUT" && pwd)

info() { printf '\n\033[1;33m==== %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }

. /etc/os-release
DEB=${VERSION_ID%%.*}
[ "$DEB" -ge 13 ] 2>/dev/null || die "Inspectan: Debian 13 or later is needed (rustc >= 1.85)"
GS_ABI=${GS_ABI:-$(/sbin/ldconfig -p | sed -n 's/^[[:space:]]*libgnustep-base\.so\.\([0-9][0-9.]*\) .*/\1/p' | head -1)}
[ -n "$GS_ABI" ] || die "Inspectan: no libgnustep-base (NEXTSPACE-J's core libraries) on this system"

W=$(mktemp -d /var/tmp/inspectan-build.XXXXXX)
trap 'rm -rf "$W"' EXIT
cp -a "$SRC" "$W/inspectan"
rm -rf "$W/inspectan/.git" "$W/inspectan/target"

# NAME (UPSTREAM) unstable; -> NAME (UPSTREAM<SUFFIX>) CODENAME;
set_version() {
  sed -i "1s/(\([^)~+]*\)[^)]*) [a-z]*;/(\1$2) $VERSION_CODENAME;/" "$1/debian/changelog"
  head -1 "$1/debian/changelog"
}

#---------------------------------------------------------------- inspectan
info "inspectan"
cd "$W/inspectan"
set_version . "~deb$DEB"
# NEXTSPACE-J uses Inspectan.app: the GTK GUI (python3-gi...) only if asked for
sed -i '/^Recommends:/s/\binspectan-gui\b/inspectan-gnustep | inspectan-gui/' debian/control
grep -q '^Recommends:.*inspectan-gnustep | inspectan-gui' debian/control ||
  die "inspectan: Recommends not changed (debian/control changed upstream?)"
sudo apt-get install -y -q build-essential >/dev/null &&
  sudo apt-get build-dep -y -q ./ >/dev/null || die "inspectan: build deps"
# The crates first (into debian/cargo-home, which debian/rules uses): a
# network failure is told as such, not in the middle of the build log
if ! CARGO_HOME="$PWD/debian/cargo-home" cargo fetch --locked > "$W/fetch.log" 2>&1; then
  tail -5 "$W/fetch.log"
  if command -v whitegatectl >/dev/null; then
    die "inspectan: the crates could not be downloaded from crates.io.
WhiteGate may have refused cargo's connection (journalctl -u whitegated:
\"no answer about app|/usr/bin/cargo\").  Allow it when WhiteGate asks on the
desktop, or for a while with:  sudo whitegatectl allow /usr/bin/cargo 30m
and run this again."
  fi
  die "inspectan: the crates could not be downloaded from crates.io (network?)"
fi
# -nc: a fresh copy (its clean would remove the fetched crates)
DEB_BUILD_OPTIONS="parallel=$(nproc) nocheck" dpkg-buildpackage -nc -us -uc -b > "$W/inspectan.log" 2>&1 ||
  { tail -30 "$W/inspectan.log"; die "inspectan failed"; }
cp "$W"/inspectan_*~deb${DEB}_*.deb "$OUT/"

#---------------------------------------------------------------- inspectan-gnustep
info "inspectan-gnustep (GNUstep base $GS_ABI)"
cd "$W/inspectan/gnustep"
set_version . "+gs$GS_ABI~deb$DEB"
# Its NEXTSPACE-J dependency is given here (debian/rules looks it up with
# dpkg -S, which knows nothing of an install.sh NEXTSPACE-J)
if [ -n "$NSJ_GNUSTEP_DEPENDS" ]; then
  sed -i "s/\${gnustep:Depends}/$NSJ_GNUSTEP_DEPENDS/" debian/control
else
  sed -i 's/\${gnustep:Depends}, //' debian/control
fi
grep -q 'gnustep:Depends' debian/control && die "inspectan-gnustep: Depends not set (debian/control changed upstream?)"
sudo apt-get install -y -q clang debhelper dpkg-dev >/dev/null || die "inspectan-gnustep: build deps"
# -d: NEXTSPACE-J's GNUstep (Build-Depends) may not be a package here
dpkg-buildpackage -d -us -uc -b > "$W/inspectan-gnustep.log" 2>&1 ||
  { tail -30 "$W/inspectan-gnustep.log"; die "inspectan-gnustep failed"; }
# Linked against the GNUstep its version names?
objdump -p debian/inspectan-gnustep/Applications/Inspectan.app/Inspectan |
  grep -q "NEEDED.*libgnustep-base\.so\.$GS_ABI\$" ||
  die "inspectan-gnustep: not linked against libgnustep-base.so.$GS_ABI"
# (dpkg-buildpackage puts them next to the source: gnustep/..)
cp "$W"/inspectan/inspectan-gnustep_*+gs${GS_ABI}~deb${DEB}_*.deb "$OUT/"

for d in "$OUT"/inspectan_*~deb${DEB}_*.deb "$OUT"/inspectan-gnustep_*+gs${GS_ABI}~deb${DEB}_*.deb; do
  echo "  $d"
done
