#!/bin/bash
#
# Build Olaireky (which app sent and received how much, and with whom; its
# own repository) for NEXTSPACE-J:
#
#   Packaging/deb/build-olaireky.sh SRC_DIR OUTPUT_DIR
#
# SRC_DIR is the Olaireky source (a checkout or an unpacked release tag).
# Makes in OUTPUT_DIR:
#
#   olaireky-nextspace Olaireky.app in /Applications, linked against the
#                      GNUstep of this system (NEXTSPACE-J's), version
#                      X+gsABI~debNN like inspectan-gnustep: ABI is the
#                      libgnustep-base soname version (e.g. 1.31), so a
#                      NEXTSPACE-J with a new GNUstep gets a newer one
#
# Olaireky only reads what whitegated (WhiteGate 0.3.0 and later) records:
# the package depends on whitegate (>= 0.3.0~).
#
# Environment:
#   NSJ_GNUSTEP_DEPENDS  extra Depends on NEXTSPACE-J (build-debs.sh:
#                        nextspace-j-core and the GNUstep ABI it provides;
#                        empty for install.sh, whose NEXTSPACE-J is not a
#                        package)
#   GS_ABI               the libgnustep-base soname version to build for
#                        (default: the one ldconfig knows)
# Uses sudo for the build tools.
set -e

SRC=$1
OUT=$2
[ -d "$SRC/gnustep/debian" ] && [ -n "$OUT" ] ||
  { echo "usage: $0 OLAIREKY_SRC_DIR OUTPUT_DIR" >&2; exit 1; }
SRC=$(cd "$SRC" && pwd)
OUT=$(mkdir -p "$OUT" && cd "$OUT" && pwd)

info() { printf '\n\033[1;33m==== %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }

. /etc/os-release
DEB=${VERSION_ID%%.*}
GS_ABI=${GS_ABI:-$(/sbin/ldconfig -p | sed -n 's/^[[:space:]]*libgnustep-base\.so\.\([0-9][0-9.]*\) .*/\1/p' | head -1)}
[ -n "$GS_ABI" ] || die "Olaireky: no libgnustep-base (NEXTSPACE-J's core libraries) on this system"

W=$(mktemp -d /var/tmp/olaireky-build.XXXXXX)
trap 'rm -rf "$W"' EXIT
mkdir "$W/olaireky"
cp -a "$SRC/gnustep" "$W/olaireky/gnustep"
cp -a "$SRC/LICENSE" "$W/olaireky/" 2>/dev/null || true

info "olaireky-nextspace (GNUstep base $GS_ABI)"
cd "$W/olaireky/gnustep"
rm -rf Olaireky.app obj debian/.debhelper debian/olaireky-gnustep debian/olaireky-nextspace debian/files \
       debian/*.substvars debian/*.debhelper.log debian/debhelper-build-stamp
# NAME (UPSTREAM) unstable; -> NAME (UPSTREAM+gsABI~debNN) CODENAME;
sed -i "1s/(\([^)~+]*\)[^)]*) [a-z]*;/(\1+gs$GS_ABI~deb$DEB) $VERSION_CODENAME;/" debian/changelog
head -1 debian/changelog
# Its NEXTSPACE-J dependency is given here (debian/rules looks it up with
# dpkg -S, which knows nothing of an install.sh NEXTSPACE-J)
if [ -n "$NSJ_GNUSTEP_DEPENDS" ]; then
  sed -i "s/\${gnustep:Depends}/$NSJ_GNUSTEP_DEPENDS/" debian/control
else
  sed -i 's/\${gnustep:Depends}, //' debian/control
fi
# The binary package is named olaireky-nextspace here (upstream:
# olaireky-gnustep): NEXTSPACE-J's apt preferences keep every "*-gnustep*"
# package away (Debian's GNUstep), and the systems that have the old
# preferences would not take an olaireky-gnustep.  It takes over the files
# of the olaireky-gnustep of NEXTSPACE-J 20261219 (Replaces only: a
# Conflicts would need a removal, which an upgrade without removals, as
# System Update makes, holds back).
sed -i 's/^Package: olaireky-gnustep$/Package: olaireky-nextspace\nReplaces: olaireky-gnustep/' debian/control
sed -i 's|debian/olaireky-gnustep|debian/olaireky-nextspace|g' debian/rules
grep -q '^Package: olaireky-nextspace$' debian/control || die "olaireky: package not renamed (debian/control changed upstream?)"
grep -q 'debian/olaireky-nextspace' debian/rules || die "olaireky: install directory not renamed (debian/rules changed upstream?)"
grep -q 'gnustep:Depends' debian/control && die "olaireky-gnustep: Depends not set (debian/control changed upstream?)"
sudo apt-get install -y -q clang debhelper dpkg-dev pkgconf libglib2.0-dev >/dev/null ||
  die "olaireky: build deps"
# -d: NEXTSPACE-J's GNUstep (Build-Depends) may not be a package here
dpkg-buildpackage -d -us -uc -b > "$W/olaireky.log" 2>&1 ||
  { tail -30 "$W/olaireky.log"; die "olaireky failed"; }
# Linked against the GNUstep its version names?
objdump -p debian/olaireky-nextspace/Applications/Olaireky.app/Olaireky |
  grep -q "NEEDED.*libgnustep-base\.so\.$GS_ABI\$" ||
  die "olaireky: not linked against libgnustep-base.so.$GS_ABI"
cp "$W"/olaireky/olaireky-nextspace_*+gs${GS_ABI}~deb${DEB}_*.deb "$OUT/"
echo "  $(ls "$OUT"/olaireky-nextspace_*+gs${GS_ABI}~deb${DEB}_*.deb)"
