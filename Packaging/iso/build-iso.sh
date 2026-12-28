#!/bin/bash
#
# NEXTSPACE-J installer ISO (Debian installer + NEXTSPACE-J), built with
# simple-cdd from the Debian mirror and the NEXTSPACE-J packages:
#
#   Packaging/iso/build-iso.sh bookworm|trixie DEB_DIR [OUTPUT_DIR]
#
#   bookworm -> i386  (Debian 12; Debian 13 has no i386 installer)
#   trixie   -> amd64 (Debian 13), or arm64 with ISO_ARCH=arm64
#
#   ISO_VARIANT=vaiop (bookworm): for the Sony VAIO type P (VPCP11, VGN-P),
#   with its kernel, settings and GPU drivers (Hardware/VAIO-P:
#   linux-image-vaiop, vaiop-tuning and vaiop-poulsback, with Poulsback's
#   poulsback-mesa, poulsback-vaapi and xserver-xorg-video-poulsback; their
#   .deb in DEB_DIR too): nextspace-j-DATE-i386-vaiop.iso
#
# DEB_DIR holds the nextspace-j*.deb of that Debian release and architecture
# (Packaging/deb/build-debs.sh), with whitegate and (Debian 13) inspectan.  Needs: sudo apt install simple-cdd gpgv
# Work files go to $ISO_WORK (default ~/nextspace-iso-work/DIST); a few GB.
#
# The installer is Japanese (language, keyboard, time zone are preset) and
# installs NEXTSPACE-J instead of a Debian desktop; it asks for the network,
# host name, accounts and disks as usual.
set -e

DIST=$1
DEBS=$2
HERE=$(cd "$(dirname "$0")" && pwd)
case "$DIST" in
  bookworm) ARCH=i386;  DEBVER=12 ;;
  trixie)   ARCH=${ISO_ARCH:-amd64}; DEBVER=13 ;;
  *) echo "usage: [ISO_ARCH=arm64] $0 bookworm|trixie DEB_DIR [OUTPUT_DIR]" >&2; exit 1 ;;
esac
VARIANT=${ISO_VARIANT:-}
case "$VARIANT" in
  "") ;;
  vaiop) [ "$DIST" = bookworm ] || { echo "ISO_VARIANT=vaiop: bookworm (i386) only" >&2; exit 1; } ;;
  *) echo "unknown ISO_VARIANT: $VARIANT (vaiop)" >&2; exit 1 ;;
esac
case "$DIST-$ARCH" in
  bookworm-i386 | trixie-amd64 | trixie-arm64) ;;
  *) echo "no ISO for $DIST $ARCH (bookworm: i386; trixie: amd64, arm64)" >&2; exit 1 ;;
esac
[ -d "$DEBS" ] || { echo "no directory: $DEBS" >&2; exit 1; }
DEBS=$(cd "$DEBS" && pwd)
OUT=$(mkdir -p "${3:-$HERE/out}" && cd "${3:-$HERE/out}" && pwd)
WORK=${ISO_WORK:-$HOME/nextspace-iso-work}/$DIST${VARIANT:+-$VARIANT}
command -v build-simple-cdd >/dev/null || { echo "simple-cdd is not installed" >&2; exit 1; }
command -v gpgv >/dev/null || { echo "gpgv is not installed (sudo apt install gpgv)" >&2; exit 1; }

# The packages of this release only (version ~debNN, architecture)
mkdir -p "$WORK/local"
rm -f "$WORK/local"/*.deb
n=0
for deb in "$DEBS"/nextspace-j*_*~deb${DEBVER}_${ARCH}.deb "$DEBS"/whitegate_*~deb${DEBVER}_${ARCH}.deb \
           "$DEBS"/olaireky-nextspace_*~deb${DEBVER}_${ARCH}.deb \
           "$DEBS"/inspectan_*~deb${DEBVER}_${ARCH}.deb "$DEBS"/inspectan-gnustep_*~deb${DEBVER}_${ARCH}.deb; do
  [ -e "$deb" ] || continue
  cp "$deb" "$WORK/local/"; n=$((n + 1))
done
[ $n -gt 0 ] || { echo "no nextspace-j*~deb${DEBVER}_${ARCH}.deb in $DEBS" >&2; exit 1; }
if [ "$VARIANT" = vaiop ]; then
  VAIOP_PKGS="vaiop-tuning vaiop-poulsback poulsback-mesa poulsback-vaapi xserver-xorg-video-poulsback"
  for p in linux-image-vaiop $VAIOP_PKGS; do
    ls "$DEBS"/${p}_*~deb${DEBVER}_*.deb >/dev/null 2>&1 || { echo "ISO_VARIANT=vaiop: no ${p}_*~deb${DEBVER}_*.deb in $DEBS" >&2; exit 1; }
  done
  # the newest kernel (linux-image-vaiop depends on it), the settings and
  # the GPU drivers (Poulsback's user space; the kernel has its driver)
  k=$(ls "$DEBS"/linux-image-vaiop_*~deb${DEBVER}_${ARCH}.deb | sort -V | tail -1)
  kpkg=$(dpkg-deb -f "$k" Depends | sed 's/ *(.*//; s/,.*//')
  cp "$k" "$(ls "$DEBS"/${kpkg}_*~deb${DEBVER}_${ARCH}.deb | sort -V | tail -1)" "$WORK/local/"
  for p in $VAIOP_PKGS; do
    cp "$(ls "$DEBS"/${p}_*~deb${DEBVER}_*.deb | sort -V | tail -1)" "$WORK/local/"
  done
fi
VERSION=$(dpkg-deb -f "$(ls "$WORK"/local/nextspace-j-desktop_*.deb)" Version)

# Installer images (dists/DIST/main/installer-ARCH/current/images), verified
# against Debian's signed Release file.  simple-cdd would also fetch the i386
# images for an amd64 build (an old debian-cd need), which Debian 13 no longer
# has: give it the installer ourselves (custom_installer).
get_installer() {
  local base="http://deb.debian.org/debian/dists/$DIST" di="$WORK/installer"
  local rel="main/installer-$ARCH/current/images"
  local d="$di/installer-$ARCH/current/images"
  rm -rf "$di"; mkdir -p "$d"
  wget -q -O "$di/Release" "$base/Release"
  wget -q -O "$di/Release.gpg" "$base/Release.gpg"
  gpgv --keyring /usr/share/keyrings/debian-archive-keyring.gpg \
       "$di/Release.gpg" "$di/Release" 2>/dev/null || { echo "Release: bad signature" >&2; exit 1; }
  wget -q -O "$d/SHA256SUMS" "$base/$rel/SHA256SUMS"
  local want
  want=$(awk -v f="$rel/SHA256SUMS" '/^SHA256:/{s=1; next} /^[A-Za-z]/{s=0} s && $3 == f {print $1}' "$di/Release")
  [ "$(sha256sum < "$d/SHA256SUMS" | cut -d' ' -f1)" = "$want" ] || { echo "SHA256SUMS: bad checksum" >&2; exit 1; }
  # The CD installer: everything under ./cdrom/
  grep ' \./cdrom/' "$d/SHA256SUMS" | while read -r sum f; do
    f=${f#./}
    mkdir -p "$d/$(dirname "$f")"
    wget -q -O "$d/$f" "$base/$rel/$f"
    echo "$sum  $d/$f" | sha256sum -c --quiet - || { echo "$f: bad checksum" >&2; exit 1; }
  done
  echo "Installer: $(grep -c ' \./cdrom/' "$d/SHA256SUMS") files of installer-$ARCH (verified)"
}
# Debian 12 has the i386 installer: simple-cdd downloads it itself.  But
# debian-cd's boot script for bookworm leaves "installer-%ARCH%" in the
# path of the optional images (its trixie script resets it): give the path.
CUSTOM_INSTALLER=""
if [ "$DIST" = trixie ]; then
  get_installer
  CUSTOM_INSTALLER="custom_installer=\"$WORK/installer\""
else
  CUSTOM_INSTALLER="export DI_DIR=\"$WORK/tmp/mirror/dists/$DIST/main/installer-$ARCH/current/images\""
fi

rm -rf "$WORK/profiles"
cp -r "$HERE/profiles" "$WORK/profiles"
# arm64 boots with UEFI only: its GRUB instead of the x86 boot loaders
if [ "$ARCH" = arm64 ]; then
  sed -i -e '/^\(grub-pc\|syslinux\|grub-efi-amd64-signed\|grub-efi-ia32\)$/d' \
         "$WORK/profiles/default.downloads"
  printf 'grub-efi-arm64\ngrub-efi-arm64-signed\n' >> "$WORK/profiles/default.downloads"
fi
# Firmware (non-free-firmware) on the image, as on Debian's official images:
# the installer (hw-detect) finds the files a driver asks for in
# /firmware/Contents-firmware, uses them (Wi-Fi during the install) and
# installs their packages.  The packages must be in simple-cdd's mirror.
FIRMWARE="firmware-iwlwifi firmware-realtek firmware-atheros firmware-brcm80211
          firmware-libertas firmware-misc-nonfree firmware-amd-graphics
          firmware-sof-signed bluez-firmware"
# Debian 13 split these out of firmware-misc-nonfree
[ "$DIST" = trixie ] && FIRMWARE="$FIRMWARE firmware-mediatek firmware-intel-misc firmware-intel-graphics"
printf '%s\n' $FIRMWARE >> "$WORK/profiles/default.downloads"
# Bluetooth of Intel Macs with a UART chip (MacBook8,1): the postinst
# installs nextspace-j-apple-bt-dkms there, built with DKMS (and the headers)
if [ "$ARCH" = amd64 ] && ls "$WORK"/local/nextspace-j-apple-bt-dkms_*.deb >/dev/null 2>&1; then
  printf 'nextspace-j-apple-bt-dkms\ndkms\nlinux-headers-amd64\n' >> "$WORK/profiles/default.downloads"
fi
# Inspectan scans the files outside the packages with ClamAV (a Recommends
# of inspectan: installed and on the image for sure)
if ls "$WORK"/local/inspectan_*.deb >/dev/null 2>&1; then
  printf 'clamav\nclamav-freshclam\n' >> "$WORK/profiles/nextspace-j.packages"
  # AppArmor's profiles, as in Debian's own installation: the kernel has it
  # on, and without them Inspectan's first login reports a problem
  printf 'apparmor\n' >> "$WORK/profiles/nextspace-j.packages"
fi
# The VAIO type P: its kernel (GRUB starts it first, without initramfs:
# vaiop-tuning's 09_vaiop-fast; Debian's 686 kernel stays as the spare)
# and the GPU drivers (vaiop-poulsback brings the rest)
if [ "$VARIANT" = vaiop ]; then
  printf 'linux-image-vaiop\nvaiop-tuning\nvaiop-poulsback\n' >> "$WORK/profiles/nextspace-j.packages"
fi
cat > "$WORK/nextspace-j.conf" <<EOF
profiles="nextspace-j"
auto_profiles="nextspace-j"
debian_mirror="http://deb.debian.org/debian/"
security_mirror="http://deb.debian.org/debian-security/"
mirror_components="main non-free-firmware"
local_packages="$WORK/local"
$CUSTOM_INSTALLER
export ARCH=$ARCH
export ARCHES=$ARCH
# Japanese installer: these are asked before the preseed file is read
export KERNEL_PARAMS="preseed/file=/cdrom/simple-cdd/default.preseed locale=ja_JP.UTF-8 keyboard-configuration/xkb-keymap=jp"
export DISKINFO="NEXTSPACE-J $VERSION${VARIANT:+ ($VARIANT)}: Debian GNU/Linux $DEBVER $DIST $ARCH"
# No 32-bit UEFI boot files on the amd64 image: they come from the i386
# installer, which Debian 13 does not have
export DISABLE_UEFI_32=1
# One image with everything (Chromium, Firefox, CJK fonts: more than a CD)
export DISKTYPE=DVD
export MAXCDS=1
export OMIT_MANUAL=1
export OMIT_RELEASE_NOTES=1
export DOJIGDO=0
# The firmware above: in /firmware with Contents-firmware.  No DEP11 (the
# modalias patterns): simple-cdd's mirror has no dep11 metadata
export FORCE_FIRMWARE=1
export NONFREE_COMPONENTS="non-free-firmware"
export DEP11=0
EOF

cd "$WORK"
# (no image of an earlier build may pass for this one if this fails)
rm -f images/*.iso
set -o pipefail
build-simple-cdd --conf nextspace-j.conf --dist "$DIST" 2>&1 | tee build.log
iso=$(ls -t images/*.iso | head -1)
# The packages on the image must be those of DEB_DIR, not older ones of the
# mirror kept in $WORK
xorriso -indev "$iso" -find /pool -name '*.deb' 2>/dev/null > contents.txt
for p in nextspace-j nextspace-j-core nextspace-j-desktop whitegate inspectan; do
  for deb in local/${p}_*.deb; do
    [ -e "$deb" ] || continue
    grep -qF "/${deb##*/}'" contents.txt || { echo "not on the image: ${deb##*/}" >&2; exit 1; }
  done
done
name="nextspace-j-$(echo "$VERSION" | cut -c1-8)-${ARCH}${VARIANT:+-$VARIANT}.iso"   # e.g. nextspace-j-20261128-amd64.iso
cp "$iso" "$OUT/$name"
(cd "$OUT" && sha256sum "$name" > "$name.sha256")
echo "ISO: $OUT/$name ($(du -h "$OUT/$name" | cut -f1))"
