#!/bin/bash
#
# nextspace-j-macbook12: the 12-inch MacBooks (Hardware/MacBook12, with the
# MacBook8,1's drivers of Hardware/MacBook8.1), for Debian 13 amd64:
#
#   Packaging/deb/build-macbook12.sh OUTPUT_DIR [KERNEL_RELEASE]
#
# The audio drivers are built for KERNEL_RELEASE (default: the running one;
# its headers must be installed) and are in the package: a live system
# cannot build them.  Work files: $MB12_WORK (default ~/nextspace-iso-work/
# macbook12/pkg).  No root needed.
set -e
umask 022
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
K=${2:-$(uname -r)}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
H=$ROOT/Hardware/MacBook12 M=$ROOT/Hardware/MacBook8.1
. /etc/os-release
VERSION=$(git -C "$ROOT" log -1 --format=%cd --date=format:%Y%m%d.%H%M)+g$(git -C "$ROOT" rev-parse --short=8 HEAD)~deb${VERSION_ID%%.*}
W=${MB12_WORK:-$HOME/nextspace-iso-work/macbook12/pkg}
P=$W/root
rm -rf "$P"; mkdir -p "$P/DEBIAN" "$W/cache"
[ -e "$M/cache" ] && cp -n "$M"/cache/linux-*.tar.xz "$W/cache/" 2>/dev/null || true
MB81_WORK=$W "$M/build.sh" "$K" > "$W/modules.log" 2>&1 || { tail -20 "$W/modules.log"; exit 1; }

L=usr/lib/nextspace-j-macbook12 S=usr/share/nextspace-j-macbook12
for m in snd-hda-intel snd-hda-codec-generic snd-hda-codec-cirrus snd-hda-codec-cirrus-a1534; do
  install -D -m 644 "$W/build-$K/$m.ko" "$P/usr/lib/modules/$K/updates/macbook81/$m.ko"
  strip --strip-debug "$P/usr/lib/modules/$K/updates/macbook81/$m.ko"
done
install -D -m 755 "$H/setup" "$P/$L/setup"
install -D -m 755 "$M/build.sh" "$P/$L/build.sh"
install -D -m 644 -t "$P/$L/patches" "$M"/patches/*
install -D -m 644 -t "$P/$L/audio" "$H"/audio/patch_cirrus_a1534*
install -D -m 644 "$H/audio/nsj-a1534.conf" "$P/usr/share/pulseaudio/alsa-mixer/profile-sets/nsj-a1534.conf"
install -D -m 644 -t "$P/usr/share/pulseaudio/alsa-mixer/paths" "$H"/audio/nsj-a1534-{out,in}put.conf
install -D -m 644 "$H/audio/89-nextspace-j-a1534.rules" "$P/usr/lib/udev/rules.d/89-nextspace-j-a1534.rules"
install -D -m 644 "$H/89-nextspace-j-macbook12-nvme.rules" "$P/usr/lib/udev/rules.d/89-nextspace-j-macbook12-nvme.rules"
install -D -m 644 -t "$P/$S/mb81" "$M"/conf/macbook81-audio.conf "$M"/conf/macbook81-speaker.pa "$M"/resume/mb81-lpss.conf
install -D -m 644 "$H/nextspace-j-macbook12.service" "$P/usr/lib/systemd/system/nextspace-j-macbook12.service"
install -D -m 644 "$H/pulse.pa" "$P/etc/pulse/default.pa.d/nextspace-j-macbook12.pa"
install -D -m 644 "$M/conf/asound.conf" "$P/usr/share/alsa/alsa.conf.d/60-mb81-speaker.conf"
install -D -m 644 /dev/stdin "$P/etc/alsa/conf.d/.keep" </dev/null; rm "$P/etc/alsa/conf.d/.keep"
ln -s /usr/share/alsa/alsa.conf.d/60-mb81-speaker.conf "$P/etc/alsa/conf.d/60-mb81-speaker.conf"
sed 's/^SUBSYSTEM=="sound", /&ATTR{[dmi\/id]product_name}=="MacBook8,1", /' "$M/conf/89-macbook81-pulse-ignore.rules" |
  install -D -m 644 /dev/stdin "$P/usr/lib/udev/rules.d/89-nextspace-j-mb81.rules"
grep -q 'dmi/id' "$P/usr/lib/udev/rules.d/89-nextspace-j-mb81.rules"
install -d "$P/usr/lib/ladspa"
gcc -O2 -Wall -fPIC -shared -s -o "$P/usr/lib/ladspa/mb81_eq.so" "$M/eq/mb81_eq.c" -lm
install -D -m 755 "$M/conf/mb81-jack-switch" "$P/$L/mb81-jack-switch"
sed -e "s|/usr/local/bin/|/$L/|" -e '/^After=/a ConditionPathExists=/run/nextspace-j-macbook12/speaker.pa' \
  "$M/conf/mb81-jack-switch.service" |
  install -D -m 644 /dev/stdin "$P/usr/lib/systemd/user/mb81-jack-switch.service"
install -D -m 755 "$M/resume/mb81-spi-sleep" "$P/usr/lib/systemd/system-sleep/mb81-spi-sleep"
install -D -m 755 "$H/initramfs-hook" "$P/usr/share/initramfs-tools/hooks/nextspace-j-macbook12"
for d in postinst.d header_postinst.d; do
  install -D -m 755 "$H/kernel-hook" "$P/etc/kernel/$d/nextspace-j-macbook12"
done
# The Apple SSD of the MacBook8,1 loses interrupts in its power saving
# states (each time a disk access waits 30 s): none for it
install -D -m 644 /dev/stdin "$P/etc/default/grub.d/nextspace-j-macbook12.cfg" <<'EOF'
# nextspace-j-macbook12: the Apple SSD without power saving states (APST):
# it lost interrupts, and a disk access waited 30 s
GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT nvme_core.default_ps_max_latency_us=0"
EOF
install -D -m 755 "$H/macbook12-check" "$P/usr/bin/macbook12-check"
install -D -m 644 "$H/README.md" "$P/usr/share/doc/nextspace-j-macbook12/README.md"
(cd "$P" && find etc -type f | sed 's|^|/|') > "$P/DEBIAN/conffiles"

cat > "$P/DEBIAN/preinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = install ] && [ -e /etc/kernel/postinst.d/zz-macbook81-audio ]; then
  echo "Hardware/MacBook8.1/install.sh is in use here: remove it first (install.sh -r)" >&2
  exit 1
fi
EOF
cat > "$P/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
if [ "\$1" = configure ]; then
  [ -e /lib/modules/$K/modules.builtin ] && depmod -a $K || true
  systemctl enable nextspace-j-macbook12.service >/dev/null 2>&1 || true
  systemctl --global enable mb81-jack-switch.service >/dev/null 2>&1 || true
  # a kernel other than the package's: its drivers now
  for k in /lib/modules/*; do
    k=\${k##*/}
    [ -e "/lib/modules/\$k/build" ] && /etc/kernel/postinst.d/nextspace-j-macbook12 "\$k" || true
  done
  [ -e /boot/grub/grub.cfg ] && update-grub >/dev/null 2>&1 || true
fi
EOF
cat > "$P/DEBIAN/prerm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ]; then
  systemctl disable nextspace-j-macbook12.service >/dev/null 2>&1 || true
  systemctl --global disable mb81-jack-switch.service >/dev/null 2>&1 || true
fi
EOF
cat > "$P/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ]; then
  rm -rf /lib/modules/*/updates/macbook81
  for k in /lib/modules/*; do depmod -a "${k##*/}" || true; done
  [ -e /boot/grub/grub.cfg ] && update-grub >/dev/null 2>&1 || true
fi
EOF
echo "activate-noawait update-initramfs" > "$P/DEBIAN/triggers"
chmod 755 "$P"/DEBIAN/{preinst,postinst,prerm,postrm}
cat > "$P/DEBIAN/control" <<EOF
Package: nextspace-j-macbook12
Version: $VERSION
Architecture: amd64
Maintainer: NEXTSPACE-J <https://github.com/wainohito/nextspace-j>
Installed-Size: $(du -sk --exclude=DEBIAN "$P" | cut -f1)
Depends: nextspace-j-apple-bt-dkms, firmware-brcm80211, polkitd, bluez, pulseaudio, pulseaudio-module-bluetooth, alsa-utils, pciutils, usbutils, linux-headers-amd64, gcc, make, curl, python3, xz-utils, ca-certificates, initramfs-tools
Section: x11
Priority: optional
Homepage: https://github.com/wainohito/nextspace-j
Description: NEXTSPACE-J on the 12-inch MacBooks
 The built-in speakers of the MacBook9,1 (2016) and MacBook10,1 (2017).
 The built-in speaker, headphone switching and sleep of the MacBook8,1 (2015),
 used on that model only, with Wi-Fi and Bluetooth; macbook12-check tells
 which parts of a 12-inch MacBook (2015-2017) work.
EOF
deb=$OUT/nextspace-j-macbook12_${VERSION}_amd64.deb
dpkg-deb --root-owner-group -Zxz --build "$P" "$deb" >/dev/null
echo "$deb ($(du -h "$deb" | cut -f1), drivers for $K)"
