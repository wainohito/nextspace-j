#!/bin/bash
#
# The live USB image for the 12-inch MacBook (A1534): starts NEXTSPACE-J
# from a USB memory without touching the disk, to try the hardware
# (LiveUSB.app, macbook12-check), and installs it from there (Calamares).
#
#   Packaging/iso/build-live-macbook12.sh DEB_DIR [OUTPUT_DIR] [STAGE...]
#
# DEB_DIR: the nextspace-j*, whitegate, inspectan* and olaireky-nextspace
# packages for Debian 13 amd64 (Packaging/deb/build-debs.sh) with
# nextspace-j-macbook12 (build-macbook12.sh).
# STAGE: root (the system), update (instead of root: newer packages of
# DEB_DIR in the tree made before), config (the live system's settings), squash,
# iso; default: all of them.
#
#   ISO_WORK    work files, some 8 GB (default ~/nextspace-iso-work/macbook12)
#   APT_CACHE   a directory with .deb files downloaded before
#   ZSTD_LEVEL  squashfs compression (default 19; 3 for a quick test)
#
# Needs debootstrap, systemd-container, xorriso, mtools, dosfstools,
# grub-efi-amd64-bin, fonts-vlgothic and GNUstep (NEXTSPACE-J) for
# LiveUSB.app; sudo (SUDO_ASKPASS works).  The image: 2 GiB at most (the
# limit of a GitHub release's file).
set -e
umask 022
HERE=$(cd "$(dirname "$0")" && pwd)
L=$HERE/live-macbook12
DEBS=$(cd "$1" && pwd)
OUT=$(mkdir -p "${2:-$HERE/out}" && cd "${2:-$HERE/out}" && pwd)
shift; [ $# -gt 0 ] && shift
STAGES=${*:-root config squash iso}
W=${ISO_WORK:-$HOME/nextspace-iso-work/macbook12}
R=$W/root
MIRROR=http://ftp.jp.debian.org/debian
export PATH=$PATH:/usr/sbin
S="sudo"; [ -n "$SUDO_ASKPASS" ] && S="sudo -A"
mkdir -p "$W"
VERSION=$(dpkg-deb -f "$(ls "$DEBS"/nextspace-j-desktop_*~deb13_amd64.deb | sort -V | tail -1)" Version)
info() { printf '\n==== %s  %s\n' "$(date +%H:%M:%S)" "$*"; }
# The system in a container of its own: nothing of this PC is mounted in it
# but the packages (so removing the tree is safe as well)
inroot() {
  $S systemd-nspawn -q --register=no --as-pid2 -D "$R" ${NBIND:-} \
     -E DEBIAN_FRONTEND=noninteractive -E LC_ALL=C.UTF-8 -E HOME=/root "$@"
}

make_repo() {
  mkdir -p "$W/repo"; rm -f "$W/repo"/*
  for p in nextspace-j nextspace-j-core nextspace-j-ja nextspace-j-input nextspace-j-extra \
           nextspace-j-dockapps nextspace-j-bootsplash nextspace-j-apple-bt-dkms nextspace-j-desktop \
           nextspace-j-macbook12 whitegate olaireky-nextspace inspectan inspectan-gnustep; do
    f=$(ls "$DEBS/${p}"_*~deb13_amd64.deb 2>/dev/null | sort -V | tail -1)
    [ -n "$f" ] || { echo "no $p in $DEBS" >&2; exit 1; }
    cp "$f" "$W/repo/"
  done
  (cd "$W/repo" && dpkg-scanpackages . /dev/null 2>/dev/null > Packages)
}

do_root() {
  info "Debian 13"
  make_repo
  $S rm -rf --one-file-system "$R"
  $S debootstrap ${APT_CACHE:+--cache-dir="$APT_CACHE"} --include=ca-certificates,locales,tzdata,sudo,dbus \
     trixie "$R" $MIRROR > "$W/debootstrap.log" 2>&1 || { tail "$W/debootstrap.log"; exit 1; }
  [ -z "$APT_CACHE" ] || $S sh -c 'cp -n "$1"/*.deb "$2/var/cache/apt/archives/"' sh "$APT_CACHE" "$R"
  $S tee "$R/etc/apt/sources.list" >/dev/null <<EOF
deb $MIRROR trixie main non-free-firmware
deb http://security.debian.org/debian-security trixie-security main non-free-firmware
deb $MIRROR trixie-updates main non-free-firmware
EOF
  echo 'deb [trusted=yes] file:/nsj-repo ./' | $S tee "$R/etc/apt/sources.list.d/build.list" >/dev/null
  printf '#!/bin/sh\nexit 101\n' | $S tee "$R/usr/sbin/policy-rc.d" >/dev/null; $S chmod 755 "$R/usr/sbin/policy-rc.d"
  echo macbook12 | $S tee "$R/etc/hostname" >/dev/null
  printf '127.0.0.1\tlocalhost\n127.0.1.1\tmacbook12\n::1\tlocalhost ip6-localhost ip6-loopback\n' | $S tee "$R/etc/hosts" >/dev/null
  $S sed -i -e 's/^# \(ja_JP.UTF-8 UTF-8\)/\1/' -e 's/^# \(en_US.UTF-8 UTF-8\)/\1/' "$R/etc/locale.gen"
  $S ln -sfn /usr/share/zoneinfo/Asia/Tokyo "$R/etc/localtime"
  echo Asia/Tokyo | $S tee "$R/etc/timezone" >/dev/null
  echo 'LANG=ja_JP.UTF-8' | $S tee "$R/etc/default/locale" >/dev/null
  printf 'XKBMODEL="pc105"\nXKBLAYOUT="jp"\nXKBVARIANT=""\nXKBOPTIONS=""\nBACKSPACE="guess"\n' | $S tee "$R/etc/default/keyboard" >/dev/null
  # (a tree that is made again if this stops: no fsync for every file)
  echo force-unsafe-io | $S tee "$R/etc/dpkg/dpkg.cfg.d/zz-build" >/dev/null
  info "NEXTSPACE-J $VERSION"
  NBIND="--bind-ro=$W/repo:/nsj-repo" inroot sh -ec '
    locale-gen >/dev/null
    apt-get update -q
    I="apt-get install -y -q -o Dpkg::Options::=--force-confold"
    # the kernel and its headers first: the DKMS module is built for them
    $I linux-image-amd64 linux-headers-amd64 initramfs-tools dkms zstd
    $I nextspace-j-desktop nextspace-j-macbook12 \
       grub-efi grub-efi-amd64 efibootmgr os-prober chrony less intel-microcode \
       firmware-brcm80211 firmware-intel-graphics firmware-misc-nonfree \
       keyboard-configuration console-setup dosfstools e2fsprogs ntfs-3g- alsa-utils
    $I live-boot live-config live-config-systemd live-tools- user-setup \
       calamares calamares-settings-debian squashfs-tools
  ' > "$W/apt.log" 2>&1 || { tail -30 "$W/apt.log"; exit 1; }
  # A live system cannot build drivers: they must be there for its kernel
  for k in $(ls "$R/lib/modules"); do
    ls "$R/lib/modules/$k/updates/macbook81/snd-hda-intel.ko" "$R/lib/modules/$k"/updates/dkms/apple-bt-serdev.ko* >/dev/null ||
      { echo "no MacBook drivers for $k (make nextspace-j-macbook12 again for it)" >&2; exit 1; }
  done
}

# Newer packages of DEB_DIR in the tree there is (instead of "root")
do_update() {
  info "NEXTSPACE-J $VERSION into the tree"
  make_repo
  printf '#!/bin/sh\nexit 101\n' | $S tee "$R/usr/sbin/policy-rc.d" >/dev/null; $S chmod 755 "$R/usr/sbin/policy-rc.d"
  NBIND="--bind-ro=$W/repo:/nsj-repo" inroot sh -ec '
    apt-get install -y -q --reinstall --allow-downgrades -o Dpkg::Options::=--force-confnew \
      $(for f in /nsj-repo/*.deb; do echo "$f"; done)' > "$W/update.log" 2>&1 || { tail -30 "$W/update.log"; exit 1; }
}

do_config() {
  info "Settings of the live system"
  (cd "$L/LiveUSB" && . /Developer/Makefiles/GNUstep.sh && make -s clean && make -s messages=no debug=no) > "$W/liveusb.log" 2>&1 ||
    { tail -20 "$W/liveusb.log"; exit 1; }
  $S rm -rf "$R/Applications/LiveUSB.app"
  $S cp -r "$L/LiveUSB/LiveUSB.app" "$R/Applications/"
  (cd "$L/LiveUSB" && rm -rf LiveUSB.app obj)
  $S mkdir -p "$R/usr/lib/nextspace-j-live" "$R/etc/live/config.conf.d" "$R/usr/NextSpace/Preferences"
  $S install -m 755 "$L/install" "$L/leave-live" "$R/usr/lib/nextspace-j-live/"
  # the security settings of a new installation, also when this tree got the
  # packages as an update
  $S rm -f "$R/etc/nextspace-j/clamav-on" "$R/etc/nextspace-j/inspectan-off"
  $S touch "$R/var/lib/nextspace-j/security-panel" "$R/var/lib/nextspace-j/security-fresh"
  # Calamares: ours over Debian's settings
  $S cp "$L/calamares/settings.conf" "$R/etc/calamares/settings.conf"
  $S cp "$L"/calamares/modules/*.conf "$R/etc/calamares/modules/"
  $S rm -rf "$R/etc/calamares/branding/nextspace-j"
  $S cp -r "$L/branding" "$R/etc/calamares/branding/nextspace-j"
  # (without Debian's own "Install Debian" icons)
  $S rm -f "$R/etc/xdg/autostart/calamares-desktop-icon.desktop"
  $S tee "$R/etc/live/config.conf.d/nextspace-j.conf" >/dev/null <<'EOF'
LIVE_HOSTNAME="macbook12"
LIVE_USERNAME="live"
LIVE_USER_FULLNAME="Live USB"
LIVE_USER_DEFAULT_GROUPS="audio cdrom dip floppy video plugdev netdev scanner bluetooth sudo"
LIVE_LOCALES="ja_JP.UTF-8"
LIVE_TIMEZONE="Asia/Tokyo"
EOF
  # Login's window: the live user's name is there already (password: live)
  $S sh -c 'sed "s/LastLoggedInUser = \"\"/LastLoggedInUser = live/" "$1/usr/NextSpace/Apps/Login.app/Resources/Login" > "$1/usr/NextSpace/Preferences/Login"' sh "$R"
  grep -q 'LastLoggedInUser = live' "$R/usr/NextSpace/Preferences/Login"
  # LiveUSB.app in the Dock, opened at the login
  K=etc/skel/Library/Preferences/.NextSpace/WMState.plist
  [ -e "$R/usr/lib/nextspace-j-live/WMState.plist" ] || $S cp "$R/$K" "$R/usr/lib/nextspace-j-live/WMState.plist"
  python3 -I - "$R/usr/lib/nextspace-j-live/WMState.plist" > "$W/WMState.plist" <<'EOF'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], "rb"))
for k in d["Dock"]:
    if k.startswith("Applications"):
        d["Dock"][k].append({"AutoLaunch": "Yes", "BuggyApplication": "No", "Forced": "No", "Lock": "No",
                             "Name": "LiveUSB.GNUstep", "Command": "/Applications/LiveUSB.app/LiveUSB",
                             "Position": "0,10"})
sys.stdout.write(plistlib.dumps(d).decode())
EOF
  $S install -m 644 "$W/WMState.plist" "$R/$K"
  # WhiteGate's introduction would open over it
  $S install -D -m 644 /dev/null "$R/etc/skel/.config/WhiteGate/WhiteGate/introduced"
  # Big downloads and scans of the whole disk: not in the live system (its
  # files are in memory)
  for u in inspectan-firstboot.service clamav-freshclam.service clamav-freshclam-once.service \
           clamav-freshclam-once.timer apt-daily.timer apt-daily-upgrade.timer man-db.timer; do
    $S mkdir -p "$R/etc/systemd/system/$u.d"
    printf '[Unit]\nConditionKernelCommandLine=!boot=live\n' | $S tee "$R/etc/systemd/system/$u.d/zz-nextspace-j-live.conf" >/dev/null
  done
  info "initramfs, cleaning"
  $S rm -f "$R/etc/apt/sources.list.d/build.list" "$R/etc/dpkg/dpkg.cfg.d/zz-build" "$R/usr/sbin/policy-rc.d"
  inroot sh -ec '
    update-initramfs -u -k all
    apt-get clean
    rm -rf /var/lib/apt/lists/* /var/log/*.log /var/log/apt/* /tmp/* /var/tmp/* /nsj-repo
    rm -f /etc/machine-id /var/lib/dbus/machine-id /etc/resolv.conf /etc/ssh/ssh_host_* /var/lib/systemd/random-seed
    touch /etc/machine-id
    dpkg --audit
    dpkg-query -W -f "\${Package} \${Version}\n"' > "$W/packages.txt" 2>"$W/config.log" || { tail "$W/config.log"; exit 1; }
  $S du -sxh "$R"
}

do_squash() {
  info "squashfs (zstd ${ZSTD_LEVEL:-19})"
  mkdir -p "$W/iso/live" "$W/sq"
  $S rm -f "$W/sq/filesystem.squashfs"
  # (its own mksquashfs, on the tree itself: nothing is mounted in it)
  $S nice "$R/lib64/ld-linux-x86-64.so.2" --library-path "$R/usr/lib/x86_64-linux-gnu" "$R/usr/bin/mksquashfs" \
     "$R" "$W/sq/filesystem.squashfs" -comp zstd -Xcompression-level "${ZSTD_LEVEL:-19}" -b 1M \
     -noappend -no-progress -quiet
  $S chown "$(id -u):$(id -g)" "$W/sq/filesystem.squashfs"
  mv "$W/sq/filesystem.squashfs" "$W/iso/live/"
}

do_iso() {
  info "ISO"
  k=$(ls "$R"/boot/vmlinuz-* | sort -V | tail -1); k=${k##*/vmlinuz-}
  mkdir -p "$W/iso/live" "$W/iso/boot/grub/fonts" "$W/iso/.disk"
  $S cp "$R/boot/vmlinuz-$k" "$W/iso/live/vmlinuz"; $S cp "$R/boot/initrd.img-$k" "$W/iso/live/initrd.img"
  $S chown -R "$(id -u):$(id -g)" "$W/iso"; chmod -R u+rw,go+r "$W/iso"
  cp "$L/grub.cfg" "$L/theme.txt" "$L/sel_c.png" "$W/iso/boot/grub/"
  echo "NEXTSPACE-J $VERSION (MacBook 12-inch live)" > "$W/iso/.disk/info"
  cp "$W/packages.txt" "$W/iso/live/packages.txt"
  # a font big enough for 226 dpi, with the characters of the menu only
  r=$(python3 -I -c 'import sys
print(",".join("0x%x-0x%x" % (c, c) for c in sorted({ord(c) for c in open(sys.argv[1], encoding="utf-8").read() if ord(c) > 0x7e})))' "$L/grub.cfg")
  grub-mkfont -n NSJ -s 32 -r "0x20-0x7e,$r" -o "$W/iso/boot/grub/fonts/nsj.pf2" \
    /usr/share/fonts/truetype/vlgothic/VL-Gothic-Regular.ttf
  rm -f "$W/iso/boot/grub/fonts/lines.pf2"
  # EFI: GRUB in one file, which looks for this image and reads its grub.cfg
  cat > "$W/embed.cfg" <<'EOF'
search --no-floppy --file --set=root /live/filesystem.squashfs
set prefix=($root)/boot/grub
configfile $prefix/grub.cfg
EOF
  grub-mkstandalone -O x86_64-efi -o "$W/BOOTX64.EFI" --locales= --fonts= --themes= \
    --modules="part_gpt part_msdos iso9660 fat search search_fs_file normal configfile linux gfxterm gfxmenu png font all_video efi_gop echo test halt reboot" \
    "boot/grub/grub.cfg=$W/embed.cfg" 2>/dev/null
  rm -f "$W/efi.img" "$W/report.img"
  mkfs.vfat -C -n NSJ-BOOT "$W/efi.img" 16384 >/dev/null
  mmd -i "$W/efi.img" ::/EFI ::/EFI/BOOT; mcopy -i "$W/efi.img" "$W/BOOTX64.EFI" ::/EFI/BOOT/BOOTX64.EFI
  # the place for macbook12-check's reports (a partition of its own: the
  # rest of the image is read-only)
  mkfs.vfat -C -n NSJ-REPORT "$W/report.img" 16384 >/dev/null
  printf '\357\273\277MacBook 12インチの動作確認の記録が、ここに保存されます。\r\n' > "$W/README.txt"
  mcopy -i "$W/report.img" "$W/README.txt" ::/README.txt
  name=nextspace-j-$(echo "$VERSION" | cut -c1-8)-macbook12-live.iso
  xorriso -as mkisofs -quiet -V NSJ_MACBOOK12 -iso-level 3 -J -joliet-long -r -partition_offset 16 \
    -append_partition 2 0xef "$W/efi.img" -append_partition 3 0x0c "$W/report.img" -appended_part_as_gpt \
    -e --interval:appended_partition_2:all:: -no-emul-boot -o "$OUT/$name" "$W/iso"
  n=$(stat -c %s "$OUT/$name")
  (cd "$OUT" && sha256sum "$name" > "$name.sha256")
  echo "ISO: $OUT/$name  $n bytes"
  [ "$n" -lt 2147483648 ] || { echo "over 2 GiB: too big for a GitHub release" >&2; exit 1; }
}

for s in $STAGES; do do_$s; done
info "done"
