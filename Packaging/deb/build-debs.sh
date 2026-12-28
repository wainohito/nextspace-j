#!/bin/bash
#
# Build the NEXTSPACE-J .deb packages.
#
# Run on a Debian system where NEXTSPACE-J was installed with install.sh
# from the same commit (the build of each part uses the headers and libraries
# of the installed parts), as the normal user who ran install.sh:
#
#   Packaging/deb/build-debs.sh [--clean] [output directory]
#                                   (default output: Packaging/deb/out)
#
# The staging trees are kept in /var/tmp/nextspace-j-stage: a run that
# stopped continues with the parts not staged yet (also after a new commit;
# use --clean for packages to publish, and after changes of staged parts).
#
# Packages (version: commit date + hash, ~debNN for the Debian release):
#   nextspace-j-core      libraries: libdispatch, CoreFoundation, libobjc2,
#                         gnustep-make, libwraster, libs-base/gui/back
#   nextspace-j           Frameworks and applications (Login, Workspace...)
#   nextspace-j-ja        Japanese environment: session scripts, first login
#                         settings, fonts, system settings, the input method
#                         (nextspace-j-input on amd64, else fcitx5 + Mozc)
#   nextspace-j-input     amd64: Japanese input without fcitx5 (NBInputMethod:
#                         GNUstep, GTK 3, Qt 5/6) with Mozc 3.33 and Mozlumi,
#                         built from pinned sources (needs the network;
#                         NBIME=0: not built, fcitx5 as on other architectures)
#   nextspace-j-extra     Applications/Extra and the browser wrappers
#   nextspace-j-dockapps  /Applications/Dockapps
#   nextspace-j-bootsplash  the boot screen (OS/bootsplash)
#   nextspace-j-apple-bt-dkms
#                         amd64: Hardware/apple-bt-serdev (DKMS), the UART
#                         Bluetooth of Intel Macs (MacBook8,1)
#   nextspace-j-desktop   all of the above with Firefox, Chromium and WhiteGate
#   whitegate             with WHITEGATE_SRC=DIR (a checkout of WhiteGate)
#   olaireky-nextspace    with OLAIREKY_SRC=DIR (a checkout of Olaireky, how
#                         much each app sent and received; needs WhiteGate
#                         0.3.0 or later): build-olaireky.sh
#   inspectan, inspectan-gnustep
#                         with INSPECTAN_SRC=DIR (a checkout of Inspectan;
#                         Debian 13 and later): build-inspectan.sh
set -e
# Files are staged (and the parts installed with sudo) with the umask of
# the caller: with 077 (a shell that kept a secret file private, say),
# nextspace-j-core 20261207.0917 for amd64 shipped headers and gnustep-base's
# resources readable by root only.  Packages get their modes from here.
umask 022

if [ "$1" = --clean ]; then clean=1; shift; fi
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
SRC="$ROOT/Packaging/Sources"
EXTRA_DIR="$SRC/extra"
OUT=$(mkdir -p "${1:-$HERE/out}" && cd "${1:-$HERE/out}" && pwd)

. /etc/os-release
DEB=${VERSION_ID%%.*}
ARCH=$(dpkg --print-architecture)
MULTIARCH=$(dpkg-architecture -qDEB_HOST_MULTIARCH)
VERSION=$(git -C "$ROOT" log -1 --format=%cd --date=format:%Y%m%d.%H%M)+g$(git -C "$ROOT" rev-parse --short=8 HEAD)~deb$DEB
MAINTAINER="NEXTSPACE-J <https://github.com/wainohito/nextspace-j>"
APT_URL=https://wainohito.github.io/nextspace-j-apt/
. "$SRC/debian-$DEB.deps.sh"

STAGE=/var/tmp/nextspace-j-stage
# (staged parts are reused even if the commit changed: --clean for a release)
[ -n "$clean" ] && rm -rf "$STAGE"
mkdir -p "$STAGE"
# staged NAME: true when NAME was staged by an earlier run
staged() { [ -e "$STAGE/.done-$1" ]; }
done_staging() { touch "$STAGE/.done-$1"; }

# Non-interactive runs can set SUDO_ASKPASS (also for the /bin/sh scripts)
if [ -n "$SUDO_ASKPASS" ]; then
  mkdir -p "$STAGE/.sudo"
  printf '#!/bin/sh\nexec /usr/bin/sudo -A "$@"\n' > "$STAGE/.sudo/sudo"
  chmod 755 "$STAGE/.sudo/sudo"
  export PATH="$STAGE/.sudo:$PATH"
fi

info() { printf '\n\033[1;33m==== %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }

# Comma separated, unique
deplist() { tr ' \n' '\n\n' | sed '/^$/d' | sort -u | paste -sd, | sed 's/,/, /g'; }

# Debian packages of the shared libraries the ELF files under $1 need (the
# libraries of our own packages are not dpkg-owned on the build system)
shlib_deps() {
  local f lib path pkg
  find "$1" -type f \( -perm -u+x -o -name '*.so*' \) -print0 |
    xargs -0 -r file -N -F '|' | grep -E '\| *ELF' | cut -d'|' -f1 |
    while read -r f; do objdump -p "$f" 2>/dev/null | awk '/NEEDED/{print $2}'; done |
    sort -u | while read -r lib; do
      # (the build architecture's library: ldconfig also lists the other
      # ones, libc6-amd64's /lib64 on i386 first, for one)
      path=$(/sbin/ldconfig -p | awk -v l="$lib" -v ma="/$MULTIARCH/" '
        $1 == l { if (!first) first = $NF; if (!own && index($NF, ma)) own = $NF }
        END { print (own ? own : first) }')
      [ -n "$path" ] || continue
      path=$(readlink -f "$path")
      pkg=$(dpkg -S "$path" 2>/dev/null || dpkg -S "${path#/usr}" 2>/dev/null || true)
      [ -n "$pkg" ] && echo "${pkg%%:*}" | cut -d, -f1
    done | sed 's/:.*//' | grep -v '^nextspace-j' | sort -u
  # (our own packages, installed on the build system, are given with versions)
}

# make_deb NAME "DEPENDS" "SHORT DESCRIPTION" "LONG DESCRIPTION"
# The tree is $STAGE/NAME; optional maintainer scripts in $STAGE/NAME.debian/
# (PROVIDES=..., when set: the package's Provides)
make_deb() {
  local name=$1 depends=$2 short=$3 long=$4 dir="$STAGE/$1" size
  rm -rf "$dir/DEBIAN"
  mkdir -p "$dir/DEBIAN"
  if [ -d "$STAGE/$name.debian" ]; then
    cp "$STAGE/$name.debian"/* "$dir/DEBIAN/"
    chmod 755 "$dir"/DEBIAN/{preinst,postinst,prerm,postrm} 2>/dev/null || true
  fi
  # Staged with the user's umask (002): nothing may be writable by others
  # (GNUstep ignores a group-writable GlobalDefaults.plist, for one)
  find "$dir" ! -type l ! -path "$dir/DEBIAN*" -exec chmod go-w {} +
  # ...and everything must be readable by everyone (but the sudoers rules)
  local private
  private=$(find "$dir" ! -type l ! -path "$dir/DEBIAN*" ! -path "$dir/etc/sudoers.d/*" \
                 ! -perm -o+r -printf '  /%P\n' | head -20)
  [ -z "$private" ] || die "$name: files not readable by everyone (umask?):
$private"
  if [ -d "$dir/etc" ]; then
    (cd "$dir" && find etc -type f | sed 's|^|/|') > "$dir/DEBIAN/conffiles"
  fi
  size=$(du -sk --exclude=DEBIAN "$dir" | cut -f1)
  cat > "$dir/DEBIAN/control" <<EOF
Package: $name
Version: $VERSION
Architecture: $ARCH
Maintainer: $MAINTAINER
Installed-Size: $size
Depends: $depends
Section: x11
Priority: optional
Homepage: https://github.com/wainohito/nextspace-j
Description: $short
$(echo "$long" | fold -s -w 72 | sed 's/^/ /')
EOF
  [ -z "$PROVIDES" ] || sed -i "/^Depends:/a Provides: $PROVIDES" "$dir/DEBIAN/control"
  dpkg-deb --root-owner-group -Zxz --build "$dir" "$OUT/${name}_${VERSION}_${ARCH}.deb" >/dev/null
  echo "  $OUT/${name}_${VERSION}_${ARCH}.deb ($(du -h "$OUT/${name}_${VERSION}_${ARCH}.deb" | cut -f1))"
}

run_sources() {  # DEST script...
  local dest=$1; shift
  for s in "$@"; do
    info "Packaging/Sources/$s -> $(basename "$dest")"
    (cd "$SRC" && ./"$s" "$dest") || die "$s failed"
  done
}

#================================================================ core
info "nextspace-j-core"
P="$STAGE/nextspace-j-core"
if ! staged core; then
  rm -rf "$P"
  run_sources "$P" 0_build_libdispatch.sh 1_build_libcorefoundation.sh 2_build_libobjc2.sh \
              3_build_core.sh 3_build_tools-make.sh 4_build_libwraster.sh \
              5_build_libs-base.sh 6_build_libs-gui.sh 7_build_libs-back.sh
  done_staging core
fi
install -D -m 644 "$EXTRA_DIR/apt-preferences-nextspace" "$P/etc/apt/preferences.d/nextspace"
mkdir -p "$STAGE/nextspace-j-core.debian"
cat > "$STAGE/nextspace-j-core.debian/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
  ldconfig
  for s in gdomap gdnc gdnc-local gpbs; do
    systemctl enable /usr/NextSpace/lib/systemd/$s.service >/dev/null 2>&1 || true
  done
  if [ -d /run/systemd/system ]; then
    systemctl daemon-reload || true
    # Started now on a first install; on an upgrade they are not restarted
    # under a running session (its applications would lose the pasteboard
    # and notification servers: logout hung): the new ones run after a
    # restart (System Update asks for one).
    [ -z "$2" ] && systemctl start gdomap gdnc gpbs >/dev/null 2>&1 || true
  fi
fi
EOF
cat > "$STAGE/nextspace-j-core.debian/prerm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ]; then
  for s in gpbs gdnc-local gdnc gdomap; do
    [ -d /run/systemd/system ] && systemctl stop $s >/dev/null 2>&1 || true
    systemctl disable $s.service >/dev/null 2>&1 || true
  done
fi
EOF
cat > "$STAGE/nextspace-j-core.debian/postrm" <<'EOF'
#!/bin/sh
set -e
[ "$1" = remove ] && ldconfig || true
EOF

#================================================================ nextspace
info "nextspace-j"
P="$STAGE/nextspace-j"
if ! staged nextspace; then
  rm -rf "$P"
  run_sources "$P" 8_build_Frameworks.sh
  # The applications compile and link against the frameworks of the system
  # (/usr/NextSpace), not the staged ones: put the new ones there first, or
  # an application that uses something new in a framework does not build
  # (the installed package is replaced by this build's anyway).  As new
  # files, not written over the old ones: a running session keeps the
  # libraries it has mapped (written over, its Workspace and Login crashed)
  sudo cp -dR --remove-destination --preserve=mode,timestamps "$P/usr/NextSpace/Frameworks" \
       "$P/usr/NextSpace/include" /usr/NextSpace/ && sudo ldconfig ||
    die "installing the new frameworks failed"
  run_sources "$P" 9_build_Applications.sh
  done_staging nextspace
fi
# fontconfig (cairo backend, GTK...) reads NEXTSPACE's fonts (/Library/Fonts:
# Times, Helvetica... of the panels) only with this (8_build_Frameworks.sh
# makes it on a source install, not when staging)
mkdir -p "$P/etc/fonts/conf.d"
ln -sfn /usr/NextSpace/Frameworks/DesktopKit.framework/Resources/25-nextspace-fonts.conf \
        "$P/etc/fonts/conf.d/25-nextspace-fonts.conf"
mkdir -p "$STAGE/nextspace-j.debian"
cat > "$STAGE/nextspace-j.debian/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
  ldconfig
  # NEXTSPACE's fonts for fontconfig (25-nextspace-fonts.conf)
  command -v fc-cache >/dev/null 2>&1 && fc-cache -s >/dev/null 2>&1 || true
  # The Login window is the display manager
  if [ -z "$2" ]; then
    systemctl disable display-manager.service >/dev/null 2>&1 || true
    systemctl enable /usr/NextSpace/lib/systemd/loginwindow.service >/dev/null 2>&1 || true
    systemctl set-default graphical.target >/dev/null 2>&1 || true
  fi
  # Login's settings hold commands root executes: root's only (older
  # versions made them writable by a random group)
  if [ -d /usr/NextSpace/Preferences ]; then
    chown -R root:root /usr/NextSpace/Preferences
    chmod 755 /usr/NextSpace/Preferences
    find /usr/NextSpace/Preferences -type f -exec chmod 644 {} +
  fi
  [ -d /run/systemd/system ] && systemctl daemon-reload || true
fi
EOF
cat > "$STAGE/nextspace-j.debian/prerm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ]; then
  systemctl disable loginwindow.service >/dev/null 2>&1 || true
  systemctl set-default multi-user.target >/dev/null 2>&1 || true
fi
EOF

#================================================================ ja
info "nextspace-j-ja"
P="$STAGE/nextspace-j-ja"
rm -rf "$P" "$STAGE/nextspace-j-ja.debian"
B="$P/usr/NextSpace/bin"
install -D -m 755 "$EXTRA_DIR/nextspace-autostart" "$B/nextspace-autostart"
install -D -m 755 "$EXTRA_DIR/nextspace-logout" "$B/nextspace-logout"
install -D -m 755 "$EXTRA_DIR/nextspace-user-setup" "$B/nextspace-user-setup"
install -D -m 755 "$EXTRA_DIR/nextspace-input-method" "$B/nextspace-input-method"
install -D -m 755 "$EXTRA_DIR/wm-setup.py" "$B/nextspace-wm-setup"
install -D -m 755 "$EXTRA_DIR/nextspace-fonts" "$B/nextspace-fonts"
# The network: NetworkManager takes the interfaces of the Debian installer
# (/etc/network/interfaces); its state in the tray; settings in Preferences
install -D -m 755 "$EXTRA_DIR/nextspace-network-migrate" "$B/nextspace-network-migrate"
# The tray icons (volume, network, Bluetooth with its pairing agent) and the
# switching of the sound output: one small C process (nextspace-tray)
pkg-config --exists gtk+-3.0 libnm libpulse-mainloop-glib json-glib-1.0 ||
  sudo apt-get install -y -q $TRAY_BUILD_DEPS >/dev/null ||
  die "nextspace-tray: $TRAY_BUILD_DEPS"
make -s -C "$EXTRA_DIR/tray" clean
make -s -C "$EXTRA_DIR/tray" CFLAGS="-O2 -g0" || die "nextspace-tray failed"
install -D -m 755 "$EXTRA_DIR/tray/nextspace-tray" "$B/nextspace-tray"
make -s -C "$EXTRA_DIR/tray" clean
# The application in use gets the CPU first (nextspace-focusboost, started
# by nextspace-autostart; the postinst gives it CAP_SYS_NICE)
pkg-config --exists xres || sudo apt-get install -y -q libxres-dev >/dev/null ||
  die "nextspace-focusboost: libxres-dev"
make -s -C "$EXTRA_DIR/focusboost" clean
make -s -C "$EXTRA_DIR/focusboost" CFLAGS="-O2 -g0" || die "nextspace-focusboost failed"
install -D -m 755 "$EXTRA_DIR/focusboost/nextspace-focusboost" "$B/nextspace-focusboost"
make -s -C "$EXTRA_DIR/focusboost" clean
# Settings for slow, low-memory machines (nextspace-lowspec: on by itself
# below 3.5 GB of RAM) and the ones for every machine (see the files)
L="$EXTRA_DIR/lowspec"
install -D -m 755 "$L/nextspace-lowspec" "$B/nextspace-lowspec"
for f in sysctl-lowspec.conf firefox-lowspec.js chromium-lowspec journald-lowspec.conf \
         90-nextspace-j-cpu-power.rules; do
  install -D -m 644 "$L/$f" "$P/usr/share/nextspace-j/lowspec/$f"
done
for u in nextspace-j-zram nextspace-j-cpu-power; do
  install -D -m 644 "$L/$u.service" "$P/usr/lib/systemd/system/$u.service"
done
install -D -m 644 "$L/tmpfiles-mglru.conf" "$P/usr/lib/tmpfiles.d/nextspace-j-mglru.conf"
# (not whitegated: the network waits for it, Before=network-pre.target, so
# at nice 10 with idle I/O it held back the network at every start)
for u in dictd upower udisks2 avahi-daemon cron anacron lm-sensors bluetooth chrony \
         apt-daily apt-daily-upgrade unattended-upgrades packagekit; do
  install -D -m 644 "$L/background.conf" \
          "$P/usr/lib/systemd/system/$u.service.d/nextspace-j-background.conf"
done
install -D -m 644 "$L/firefox-nextspace-j.js" "$P/etc/firefox-esr/nextspace-j.js"
# Bluetooth (BlueZ): the commands of Preferences > Bluetooth
install -D -m 755 "$EXTRA_DIR/nextspace-bluetooth" "$B/nextspace-bluetooth"
# the sound output: the commands of Preferences > Sound > Advanced...
install -D -m 755 "$EXTRA_DIR/nextspace-sound-output" "$B/nextspace-sound-output"
# System Update (Workspace > Info > System Update, SystemUpdate.app)
install -D -m 755 "$EXTRA_DIR/nextspace-update-helper" "$B/nextspace-update-helper"
install -D -m 755 "$EXTRA_DIR/nextspace-update-check" "$B/nextspace-update-check"
install -D -m 440 "$EXTRA_DIR/nextspace-update.sudoers" "$P/etc/sudoers.d/nextspace-update"
install -D -m 644 "$EXTRA_DIR/fcitx5-xim.conf" "$P/etc/xdg/fcitx5/conf/xim.conf"
install -D -m 644 "$EXTRA_DIR/apt-99nextspace-fonts" "$P/etc/apt/apt.conf.d/99nextspace-fonts"
# unattended-upgrades makes 20auto-upgrades itself: a later file wins
install -D -m 644 "$EXTRA_DIR/apt-20auto-upgrades" "$P/etc/apt/apt.conf.d/21nextspace-auto-upgrades"
install -D -m 755 "$EXTRA_DIR/nextspace-timezone-helper" "$B/nextspace-timezone-helper"
# The time remembered for the next start (a clock lost while off; see the file)
install -D -m 755 "$EXTRA_DIR/nextspace-clock-save" "$B/nextspace-clock-save"
for u in nextspace-j-clock.service nextspace-j-clock-save.service nextspace-j-clock.timer; do
  install -D -m 644 "$EXTRA_DIR/$u" "$P/usr/lib/systemd/system/$u"
done
# The dictionary server only while it is used (socket activation; see the
# files): installed only with dictd (Depends of the Japanese dictionaries)
for u in nextspace-j-dictd.socket nextspace-j-dictd@.service; do
  install -D -m 644 "$EXTRA_DIR/$u" "$P/usr/lib/systemd/system/$u"
done
# NetworkManager asks a page over plain HTTP whether the internet is
# reached, and so finds the networks that want a login first (the tray
# opens their page)
install -D -m 644 "$EXTRA_DIR/nm-connectivity.conf" \
        "$P/usr/lib/NetworkManager/conf.d/20-nextspace-j-connectivity.conf"
install -D -m 755 "$EXTRA_DIR/nextspace-login-setting" "$B/nextspace-login-setting"
install -D -m 440 "$EXTRA_DIR/nextspace-login-setting.sudoers" "$P/etc/sudoers.d/nextspace-login-setting"
install -D -m 440 "$EXTRA_DIR/nextspace-timezone.sudoers" "$P/etc/sudoers.d/nextspace-timezone"
for d in system user; do
  install -D -m 644 "$EXTRA_DIR/systemd-timeout.conf" "$P/etc/systemd/$d.conf.d/nextspace-timeout.conf"
done
# GNUstep's directories in /tmp are not cleaned (see the file); Debian 13
# and later: nothing in /tmp and /var/tmp by its age (Debian 12 does not)
install -D -m 644 "$EXTRA_DIR/tmpfiles-nextspace-j.conf" "$P/usr/lib/tmpfiles.d/nextspace-j.conf"
if [ "$DEB" -ge 13 ]; then
  install -D -m 644 "$EXTRA_DIR/tmpfiles-tmp.conf" "$P/etc/tmpfiles.d/tmp.conf"
fi
# ClamAV's database updates for Inspectan (Debian 13 and later): once at boot
# and daily, not also the daemon (see the files)
if [ "$DEB" -ge 13 ]; then
  for u in clamav-freshclam clamav-freshclam-once inspectan-firstboot; do
    install -D -m 644 "$EXTRA_DIR/$u-nextspace-j.conf" \
            "$P/etc/systemd/system/$u.service.d/nextspace-j.conf"
  done
  install -D -m 644 "$EXTRA_DIR/inspectan-socket-nextspace-j.conf" \
          "$P/etc/systemd/system/inspectan.socket.d/nextspace-j.conf"
fi
# Preferences > Security: how WhiteGate, Inspectan and ClamAV start
install -D -m 755 "$EXTRA_DIR/nextspace-security-helper" \
        "$P/usr/NextSpace/bin/nextspace-security-helper"
# (what gopen gives to Preferences at the first login)
install -D -m 644 /dev/null "$P/usr/share/nextspace-j/Security.notice"
# WhiteGate's first rules for NextSpace-J's apps (read at its first start)
install -D -m 644 "$EXTRA_DIR/whitegate-50-nextspace-j.json" \
        "$P/usr/share/whitegate/defaults.d/50-nextspace-j.json"
# Qt applications (WhiteGate's windows) drawn like NEXTSPACE's
pkg-config --exists Qt6Widgets || sudo apt-get install -y -q qt6-base-dev >/dev/null ||
  die "qt-style: qt6-base-dev"
make -s -C "$EXTRA_DIR/qt-style" clean
make -s -C "$EXTRA_DIR/qt-style" install DESTDIR="$P" CXXFLAGS="-O2 -g0" || die "qt-style failed"
make -s -C "$EXTRA_DIR/qt-style" clean
# The NEXTSPACE-J apt repository (updates with apt upgrade)
install -D -m 644 "$HERE/nextspace-j-archive-keyring.gpg" \
        "$P/usr/share/keyrings/nextspace-j-archive-keyring.gpg"
mkdir -p "$P/etc/apt/sources.list.d"
cat > "$P/etc/apt/sources.list.d/nextspace-j.sources" <<EOF
Types: deb
URIs: $APT_URL
Suites: $VERSION_CODENAME
Components: main
Signed-By: /usr/share/keyrings/nextspace-j-archive-keyring.gpg
EOF
mkdir -p "$STAGE/nextspace-j-ja.debian"
cat > "$STAGE/nextspace-j-ja.debian/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
  # fcitx5 for all applications, where nextspace-j-input (NBInputMethod)
  # is not installed (its own postinst sets it up)
  if [ ! -x /usr/lib/nbime/bin/nbime-start.sh ]; then
    for kv in XMODIFIERS=@im=fcitx GTK_IM_MODULE=fcitx QT_IM_MODULE=fcitx; do
      grep -q "^${kv%%=*}=" /etc/environment 2>/dev/null || echo "$kv" >> /etc/environment
    done
  fi
  # Qt applications in NEXTSPACE's look (the style plugin of this package)
  grep -q "^QT_STYLE_OVERRIDE=" /etc/environment 2>/dev/null ||
    echo "QT_STYLE_OVERRIDE=nextspace" >> /etc/environment
  # NetworkManager manages the interfaces the Debian installer configured
  # for ifupdown (/etc/network/interfaces is kept as a backup and commented
  # out).  Only the files here: the switch happens at the next boot, not in
  # the middle of an upgrade that may run over this network.
  /usr/NextSpace/bin/nextspace-network-migrate >/dev/null 2>&1 || true
  # nextspace-focusboost may give the application in use a higher priority
  # (only the user's own processes; see its source)
  setcap cap_sys_nice=ep /usr/NextSpace/bin/nextspace-focusboost 2>/dev/null || true
  # The settings for slow machines: on by themselves, once, below 3.5 GB of
  # RAM (nextspace-lowspec auto); on an upgrade, the newer files when on.
  # The multi-generational LRU and the background services' priority
  # (/usr/lib/tmpfiles.d, systemd drop-ins) for every machine.
  if [ -d /run/systemd/system ]; then
    systemctl daemon-reload || true
    systemd-tmpfiles --create nextspace-j-mglru.conf >/dev/null 2>&1 || true
  fi
  /usr/NextSpace/bin/nextspace-lowspec auto >/dev/null 2>&1 || true
  /usr/NextSpace/bin/nextspace-lowspec refresh >/dev/null 2>&1 || true
  # The time remembered at shutdown and every 15 minutes (a clock lost
  # while off), once now; NetworkManager reads its connectivity check
  systemctl enable nextspace-j-clock.service nextspace-j-clock.timer >/dev/null 2>&1 || true
  # dictd: started for each connection, not kept from the start (once: a
  # later "systemctl enable dictd" is the administrator's choice)
  if [ -x /usr/sbin/dictd ] && [ ! -e /var/lib/nextspace-j/dictd-socket ]; then
    systemctl disable dictd.service >/dev/null 2>&1 || true
    systemctl enable nextspace-j-dictd.socket >/dev/null 2>&1 || true
    if [ -d /run/systemd/system ]; then
      systemctl stop dictd.service >/dev/null 2>&1 || true
      systemctl start nextspace-j-dictd.socket >/dev/null 2>&1 || true
    fi
    mkdir -p /var/lib/nextspace-j && touch /var/lib/nextspace-j/dictd-socket
  fi
  if [ -d /run/systemd/system ]; then
    systemctl start nextspace-j-clock.service nextspace-j-clock.timer >/dev/null 2>&1 || true
    systemctl reload NetworkManager.service >/dev/null 2>&1 || true
  fi
  # NEXTSPACE profile for root (Login.app runs as root)
  [ -d /etc/skel/Library ] && mkdir -p /root/Library && cp -Rn /etc/skel/Library/. /root/Library/ || true
  [ -d /etc/skel/.config ] && cp -Rn /etc/skel/.config /root/ || true
  # Preferences > Security.  New here: WhiteGate stops only what comes in
  # (its first rules), Inspectan collects its first information, ClamAV is
  # off, and the first login says where to set it up.  An upgrade from a
  # version without the panel keeps what was running.
  if [ ! -e /var/lib/nextspace-j/security-panel ]; then
    mkdir -p /etc/nextspace-j /var/lib/nextspace-j
    if [ -n "${2:-}" ]; then touch /etc/nextspace-j/clamav-on
    else touch /var/lib/nextspace-j/security-fresh; fi
    touch /var/lib/nextspace-j/security-panel
  fi
  # the systemd drop-ins: the freshclam daemon stops (its condition is no
  # longer met) and its failure from the last boot is forgotten
  if [ -d /run/systemd/system ] && [ -e /etc/systemd/system/clamav-freshclam.service.d/nextspace-j.conf ]; then
    systemctl daemon-reload || true
    systemctl try-restart clamav-freshclam.service >/dev/null 2>&1 || true
    systemctl reset-failed clamav-freshclam.service >/dev/null 2>&1 || true
  fi
fi
EOF

cat > "$STAGE/nextspace-j-ja.debian/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ] || [ "$1" = purge ]; then
  sed -i '/^QT_STYLE_OVERRIDE=nextspace$/d' /etc/environment 2>/dev/null || true
  # the links of "nextspace-lowspec on" (into /usr/share/nextspace-j/lowspec)
  for f in /etc/sysctl.d/90-nextspace-j-lowspec.conf /etc/firefox-esr/nextspace-j-lowspec.js \
           /etc/chromium.d/nextspace-j-lowspec /etc/systemd/journald.conf.d/nextspace-j-lowspec.conf \
           /etc/udev/rules.d/90-nextspace-j-cpu-power.rules; do
    [ -L "$f" ] && rm -f "$f"
  done
  rm -f /etc/systemd/system/*.wants/nextspace-j-zram.service \
        /etc/systemd/system/*.wants/nextspace-j-cpu-power.service \
        /etc/systemd/system/*.wants/nextspace-j-clock.service \
        /etc/systemd/system/*.wants/nextspace-j-clock.timer \
        /etc/systemd/system/*.wants/nextspace-j-dictd.socket
  # the dictionary server as a daemon again
  if [ -e /var/lib/nextspace-j/dictd-socket ] && [ -x /usr/sbin/dictd ]; then
    systemctl enable dictd.service >/dev/null 2>&1 || true
  fi
  if [ -e /var/lib/nextspace-j/lowspec.wait-online ]; then
    systemctl enable NetworkManager-wait-online.service >/dev/null 2>&1 || true
  fi
fi
if [ "$1" = purge ]; then
  rm -f /var/lib/nextspace-j/lowspec /var/lib/nextspace-j/lowspec.wait-online \
        /var/lib/nextspace-j/dictd-socket /var/lib/nextspace-j/security-panel \
        /var/lib/nextspace-j/security-fresh /etc/nextspace-j/clamav-on \
        /etc/nextspace-j/inspectan-off
fi
EOF

#================================================================ input
# NBInputMethod (Packaging/Sources/extra/japanese-input): Japanese input in
# GNUstep, GTK 3/4, Qt 5/6 and XIM applications without fcitx5, with Mozc and
# Mozlumi (romaji typo fixes), switched in the tray.  amd64 only (the build
# tools of the engines are pinned for it); the others keep fcitx5 + Mozc.
WITH_NBIME=""
[ "$ARCH" = amd64 ] && [ "${NBIME:-1}" != 0 ] && WITH_NBIME=1
if [ -n "$WITH_NBIME" ]; then
  info "nextspace-j-input"
  P="$STAGE/nextspace-j-input"
  JI="$EXTRA_DIR/japanese-input"
  MA=$(dpkg-architecture -qDEB_HOST_MULTIARCH)
  # the engine servers: Bazel builds of Mozc and Mozlumi (long the first
  # time; the checkouts and Bazel's cache are kept)
  if ! staged input-engines; then
    rm -rf "$STAGE/nbime-engines"
    "$JI/build-engines.sh" "$STAGE/nbime-engines" || die "nbime engines failed"
    done_staging input-engines
  fi
  rm -rf "$P" "$P.debian"
  L="$P/usr/lib/nbime"
  install -D -m 755 "$STAGE/nbime-engines/bin/nbime-mozc" "$L/bin/nbime-mozc"
  install -D -m 755 "$STAGE/nbime-engines/bin/nbime-mozlumi" "$L/bin/nbime-mozlumi"
  install -D -m 755 "$JI/nbime-start.sh" "$L/bin/nbime-start.sh"
  # GNUstep applications: the bundle (GSAppKitUserBundles, set by
  # nextspace-autostart)
  (. /Developer/Makefiles/GNUstep.sh && make -s -C "$JI/frontend" clean &&
     make -s -C "$JI/frontend" debug=no) || die "NBInputMethod.bundle failed"
  cp -R "$JI/frontend/NBInputMethod.bundle" "$L/"
  (. /Developer/Makefiles/GNUstep.sh && make -s -C "$JI/frontend" clean)
  # its Preferences module (Japanese Input: the engine, the keys, the
  # user dictionary...)
  JP="$P/Applications/Preferences.app/Resources/JapaneseInput.preferences"
  (. /Developer/Makefiles/GNUstep.sh && make -s -C "$JI/prefs" clean &&
     make -s -C "$JI/prefs" debug=no) || die "JapaneseInput.preferences failed"
  mkdir -p "$(dirname "$JP")"
  cp -R "$JI/prefs/JapaneseInput.preferences" "$JP"
  (. /Developer/Makefiles/GNUstep.sh && make -s -C "$JI/prefs" clean)
  # GTK 3 (its cache is updated by libgtk-3's trigger), GTK 4, Qt 5/6 and XIM
  pkgs=""
  for p in qtbase5-dev qtbase5-private-dev qt6-base-dev qt6-base-private-dev libgtk-3-dev libgtk-4-dev \
           libxcb-imdkit-dev libxkbcommon-x11-dev libxcb-res0-dev; do
    dpkg -s "$p" >/dev/null 2>&1 || pkgs="$pkgs $p"
  done
  [ -z "$pkgs" ] || sudo apt-get install -y -q $pkgs >/dev/null || die "input: $pkgs"
  make -s -C "$JI/gtk" clean && make -s -C "$JI/gtk" im-nbime.so || die "im-nbime.so failed"
  install -D -m 644 "$JI/gtk/im-nbime.so" "$P/usr/lib/$MA/gtk-3.0/3.0.0/immodules/im-nbime.so"
  make -s -C "$JI/gtk" clean
  # (GTK 4 loads every module of its directory: no cache)
  make -s -C "$JI/gtk4" clean && make -s -C "$JI/gtk4" libim-nbime.so || die "GTK 4 module failed"
  install -D -m 644 "$JI/gtk4/libim-nbime.so" "$P/usr/lib/$MA/gtk-4.0/4.0.0/immodules/libim-nbime.so"
  make -s -C "$JI/gtk4" clean
  QP=libnbimeplatforminputcontextplugin.so
  make -s -C "$JI/qt" clean && make -s -C "$JI/qt" qt5/$QP qt6/$QP || die "Qt plugins failed"
  for v in 5 6; do
    install -D -m 644 "$JI/qt/qt$v/$QP" "$P/usr/lib/$MA/qt$v/plugins/platforminputcontexts/$QP"
  done
  make -s -C "$JI/qt" clean
  # XIM applications (xterm, Emacs, the dockapps): the desk, always there,
  # and the conversion it starts when one is used
  make -s -C "$JI/xim" clean && make -s -C "$JI/xim" nbime-xim nbime-xim-conv || die "nbime-xim failed"
  install -m 755 "$JI/xim/nbime-xim" "$JI/xim/nbime-xim-conv" "$L/bin/"
  strip --strip-unneeded "$L/bin/nbime-xim" "$L/bin/nbime-xim-conv"
  make -s -C "$JI/xim" clean
  find "$P" -name '*.so' -exec strip --strip-unneeded {} +
  find "$L/NBInputMethod.bundle" "$JP" -type f -perm -u+x -exec strip --strip-unneeded {} +
  find "$L/NBInputMethod.bundle" "$JP" -name stamp.make -delete	# make's, not the bundles'
  # notices
  DOC="$P/usr/share/doc/nextspace-j-input"
  mkdir -p "$DOC"
  cp "$STAGE/nbime-engines/doc/"* "$DOC/"
  install -m 644 "$JI/copyright" "$DOC/copyright"
  install -m 644 "$JI/LICENSE" "$DOC/LICENSE.NBInputMethod"
  install -m 644 "$JI/PROTOCOL.md" "$DOC/PROTOCOL.md"
  chmod 644 "$DOC"/*
  mkdir -p "$P.debian"
  cat > "$P.debian/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
  # GTK, Qt and XIM applications use NBInputMethod (fcitx5's settings of
  # older NEXTSPACE-J are replaced); the XIM server starts at the next login
  f=/etc/environment
  touch "$f"
  sed -i -e 's/^XMODIFIERS=@im=fcitx$/XMODIFIERS=@im=nbime/' \
         -e 's/^GTK_IM_MODULE=fcitx$/GTK_IM_MODULE=nbime/' \
         -e 's/^QT_IM_MODULE=fcitx$/QT_IM_MODULE=nbime/' "$f"
  grep -q '^XMODIFIERS=' "$f" || echo XMODIFIERS=@im=nbime >> "$f"
  grep -q '^GTK_IM_MODULE=' "$f" || echo GTK_IM_MODULE=nbime >> "$f"
  grep -q '^QT_IM_MODULE=' "$f" || echo QT_IM_MODULE=nbime >> "$f"
fi
EOF
  cat > "$P.debian/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ] || [ "$1" = purge ]; then
  f=/etc/environment
  [ -f "$f" ] || exit 0
  if [ -x /usr/bin/fcitx5 ]; then
    sed -i -e 's/^GTK_IM_MODULE=nbime$/GTK_IM_MODULE=fcitx/' \
           -e 's/^QT_IM_MODULE=nbime$/QT_IM_MODULE=fcitx/' \
           -e 's/^XMODIFIERS=@im=nbime$/XMODIFIERS=@im=fcitx/' "$f"
    grep -q '^XMODIFIERS=' "$f" || echo XMODIFIERS=@im=fcitx >> "$f"
  else
    sed -i -e '/^GTK_IM_MODULE=nbime$/d' -e '/^QT_IM_MODULE=nbime$/d' \
           -e '/^XMODIFIERS=@im=nbime$/d' "$f"
  fi
fi
EOF
fi

#================================================================ extra
info "nextspace-j-extra"
P="$STAGE/nextspace-j-extra"
if ! staged extra; then
  rm -rf "$P"
  # their build packages (Pantomime needs libssl-dev: not on a machine set up
  # before Mail)
  missing=$(for p in $EXTRA_APPS_BUILD_DEPS; do dpkg -s "$p" >/dev/null 2>&1 || echo "$p"; done)
  [ -z "$missing" ] || sudo apt-get install -y -q $missing >/dev/null ||
    die "Applications/Extra: $missing"
  DESTDIR="$P" NO_DOCKAPPS=1 "$ROOT/Applications/Extra/build.sh" || die "Applications/Extra failed"
  done_staging extra
fi
# NetSurf.app (the light browser of slow machines): i386 only, where
# nextspace-j-desktop brings netsurf-gtk
[ "$ARCH" = i386 ] || rm -rf "$P/Applications/NetSurf.app"

# WhiteGate.app may change WhiteGate's settings (whitegated accepts changes
# from the programs it knows and those in /etc/whitegate/trusted-programs)
mkdir -p "$STAGE/nextspace-j-extra.debian"
cat > "$STAGE/nextspace-j-extra.debian/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
  mkdir -p /etc/whitegate
  grep -qx /Applications/WhiteGate.app/WhiteGate /etc/whitegate/trusted-programs 2>/dev/null ||
    echo /Applications/WhiteGate.app/WhiteGate >> /etc/whitegate/trusted-programs
fi
EOF
cat > "$STAGE/nextspace-j-extra.debian/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ] || [ "$1" = purge ]; then
  f=/etc/whitegate/trusted-programs
  if [ -f "$f" ]; then
    grep -vx /Applications/WhiteGate.app/WhiteGate "$f" > "$f.new" || true
    mv "$f.new" "$f"
    [ -s "$f" ] || rm -f "$f"
  fi
fi
EOF

#================================================================ dockapps
info "nextspace-j-dockapps"
P="$STAGE/nextspace-j-dockapps"
if ! staged dockapps; then
  rm -rf "$P"
  DESTDIR="$P" "$ROOT/Applications/Extra/Dockapps/build.sh" || die "Dockapps failed"
  done_staging dockapps
fi
DOCKAPP_PKGS=$(awk -F'|' '!/^#/ && $4 ~ /deb:/ {sub(/.*deb:/, "", $4); gsub(/ /, "", $4); print $4}' \
               "$ROOT/Applications/Extra/Dockapps/dockapps.list")

#================================================================ bootsplash
# The boot screen (OS/bootsplash): a small C program, staged every time
info "nextspace-j-bootsplash"
P="$STAGE/nextspace-j-bootsplash"
rm -rf "$P" "$STAGE/nextspace-j-bootsplash.debian"
make -s -C "$ROOT/OS/bootsplash" clean
make -s -C "$ROOT/OS/bootsplash" DESTDIR="$P" install || die "OS/bootsplash failed"
make -s -C "$ROOT/OS/bootsplash" clean
mkdir -p "$STAGE/nextspace-j-bootsplash.debian"
cat > "$STAGE/nextspace-j-bootsplash.debian/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
  systemctl enable bootsplash.service bootsplash-next.service bootsplash-shutdown.service >/dev/null 2>&1 || true
  bootsplash-grub setup || echo "nextspace-j-bootsplash: bootsplash-grub failed" >&2
fi
EOF
cat > "$STAGE/nextspace-j-bootsplash.debian/prerm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ]; then
  systemctl disable bootsplash.service bootsplash-next.service bootsplash-shutdown.service >/dev/null 2>&1 || true
  bootsplash-grub remove || true
fi
EOF
# The initramfs again: its hook keeps fsck's report off the screen
echo "activate-noawait update-initramfs" > "$STAGE/nextspace-j-bootsplash.debian/triggers"
cat > "$STAGE/nextspace-j-bootsplash.debian/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = purge ]; then
  rm -rf /var/lib/bootsplash
fi
EOF

#================================================================ whitegate
# WhiteGate (the personal firewall, its own repository): built with its
# debian/ directory when WHITEGATE_SRC names a checkout of it; the version
# gets ~debNN like ours (the apt repository files it by that).  Only the
# whitegate package, with WhiteGate's build profile pkg.whitegate.nowmaker
# (0.2.2 and later): its Window Maker kit needs Debian's GNUstep, which the
# apt pin keeps away here (NEXTSPACE's WhiteGate.app is in nextspace-j-extra).
if [ -n "$WHITEGATE_SRC" ]; then
  info "whitegate ($WHITEGATE_SRC)"
  W="$STAGE/whitegate-build"
  rm -rf "$W"; mkdir -p "$W"
  cp -a "$WHITEGATE_SRC" "$W/whitegate"
  cd "$W/whitegate"
  rm -rf .git build debian/.debhelper debian/whitegate debian/files debian/*.substvars \
         debian/*.debhelper.log debian/*.debhelper debian/debhelper-build-stamp
  sed -i "1s/(\([^)~]*\)[^)]*) [a-z]*;/(\1~deb$DEB) $VERSION_CODENAME;/" debian/changelog
  head -1 debian/changelog
  grep -q 'pkg\.whitegate\.nowmaker' debian/control ||
    die "whitegate: WhiteGate 0.2.2 or later is needed (build profile pkg.whitegate.nowmaker)"
  sudo apt-get install -y -q build-essential >/dev/null &&
    sudo apt-get build-dep -y -q -P pkg.whitegate.nowmaker ./ >/dev/null || die "whitegate: build deps"
  dpkg-buildpackage --build-profiles=pkg.whitegate.nowmaker -us -uc -b > "$W/build.log" 2>&1 ||
    { tail -30 "$W/build.log"; die "whitegate failed"; }
  cd "$HERE"
  cp "$W"/whitegate_*~deb${DEB}_*.deb "$OUT/"
  echo "  $(ls "$OUT"/whitegate_*~deb${DEB}_*.deb)"
fi

#================================================================ inspectan
# The GNUstep ABI of nextspace-j-core (the libgnustep-base soname version,
# e.g. 1.31): nextspace-j-core provides nextspace-j-gnustep-base-ABI, and
# applications built outside this script against it (inspectan-gnustep)
# depend on that, so a GNUstep with another ABI does not break them.
GS_ABI=$(find "$STAGE/nextspace-j-core" -name 'libgnustep-base.so.*' -printf '%f\n' |
         sed -n 's/^libgnustep-base\.so\.\([0-9]*\.[0-9]*\)$/\1/p' | head -1)
[ -n "$GS_ABI" ] || die "nextspace-j-core: no libgnustep-base.so.X.Y staged"

# Inspectan (tamper detection, its own repository): built with its debian/
# directories when INSPECTAN_SRC names a checkout of it (Debian 13 and
# later: it needs rustc >= 1.85).  Its GNUstep application is linked
# against the installed NEXTSPACE-J (the same commit as these packages).
if [ -n "$INSPECTAN_SRC" ]; then
  [ "$DEB" -ge 13 ] || die "Inspectan: Debian 13 and later only"
  info "inspectan ($INSPECTAN_SRC)"
  GS_ABI=$GS_ABI \
  NSJ_GNUSTEP_DEPENDS="nextspace-j-core (>= $VERSION), nextspace-j-gnustep-base-$GS_ABI" \
    "$HERE/build-inspectan.sh" "$INSPECTAN_SRC" "$OUT" || die "inspectan failed"
fi

#================================================================ olaireky
# Olaireky (which app sent and received how much, and with whom; its own
# repository): its GNUstep application, built when OLAIREKY_SRC names a
# checkout of it, linked against the installed NEXTSPACE-J like
# inspectan-gnustep.  It reads what whitegated (WhiteGate 0.3.0 and later)
# records.
if [ -n "$OLAIREKY_SRC" ]; then
  info "olaireky-nextspace ($OLAIREKY_SRC)"
  GS_ABI=$GS_ABI \
  NSJ_GNUSTEP_DEPENDS="nextspace-j-core (>= $VERSION), nextspace-j-gnustep-base-$GS_ABI" \
    "$HERE/build-olaireky.sh" "$OLAIREKY_SRC" "$OUT" || die "olaireky failed"
fi

#================================================================ apple-bt-dkms
# Intel Macs only (amd64): the DKMS source of Hardware/apple-bt-serdev.  The
# ISO installs it on Apple machines with the ACPI device BCM2E7C.
BT_SRC="$ROOT/Hardware/apple-bt-serdev"
BT_VER=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' "$BT_SRC/dkms.conf")
if [ "$ARCH" = amd64 ]; then
  info "nextspace-j-apple-bt-dkms"
  P="$STAGE/nextspace-j-apple-bt-dkms"
  rm -rf "$P" "$P.debian"
  for f in apple-bt-serdev.c Makefile dkms.conf; do
    install -D -m 644 "$BT_SRC/$f" "$P/usr/src/apple-bt-serdev-$BT_VER/$f"
  done
  install -D -m 644 "$BT_SRC/apple-bt-serdev.conf" "$P/usr/lib/modprobe.d/apple-bt-serdev.conf"
  install -D -m 644 "$BT_SRC/README.md" "$P/usr/share/doc/nextspace-j-apple-bt-dkms/README.md"
  mkdir -p "$P.debian"
  cat > "$P.debian/postinst" <<EOF
#!/bin/sh
set -e
if [ "\$1" = configure ]; then
  dkms remove -m apple-bt-serdev -v $BT_VER --all >/dev/null 2>&1 || true
  dkms add -m apple-bt-serdev -v $BT_VER
  # every kernel with headers (DKMS builds for the kernels installed later)
  for k in /lib/modules/*; do
    k=\${k##*/}
    [ -e "/lib/modules/\$k/build" ] || continue
    dkms install -m apple-bt-serdev -v $BT_VER -k "\$k" || true
  done
  # (does nothing but on Apple machines)
  modprobe apple-bt-serdev 2>/dev/null || true
fi
EOF
  cat > "$P.debian/prerm" <<EOF
#!/bin/sh
set -e
if [ "\$1" = remove ] || [ "\$1" = upgrade ] || [ "\$1" = deconfigure ]; then
  [ "\$1" = remove ] && modprobe -r apple-bt-serdev 2>/dev/null || true
  dkms remove -m apple-bt-serdev -v $BT_VER --all >/dev/null 2>&1 || true
fi
EOF
fi

#================================================================ check
info "Files in more than one package?"
dups=$(for p in core "" ja extra dockapps ${WITH_NBIME:+input}; do
         n=nextspace-j${p:+-$p}
         (cd "$STAGE/$n" && find . ! -type d ! -path './DEBIAN/*')
       done | sort | uniq -d)
[ -z "$dups" ] || die "Files in more than one package:
$dups"
echo "none"

#================================================================ build
info "Packages ($VERSION, $ARCH)"
V="(= $VERSION)"
PROVIDES="nextspace-j-gnustep-base-$GS_ABI" \
make_deb nextspace-j-core \
  "$( (shlib_deps "$STAGE/nextspace-j-core"; echo $RUNTIME_RUN_DEPS $WRASTER_RUN_DEPS \
      $GNUSTEP_BASE_RUN_DEPS $GNUSTEP_GUI_RUN_DEPS $BACK_ART_RUN_DEPS) | deplist)" \
  "NEXTSPACE-J core libraries" \
  "GNUstep libraries (libs-base, libs-gui with the Japanese localization and inline input, libs-back), libobjc2, libdispatch, CoreFoundation, libwraster and gnustep-make for NEXTSPACE-J, a Japanese fork of the NEXTSPACE desktop."
make_deb nextspace-j \
  "nextspace-j-core $V, nextspace-j-ja $V, $( (shlib_deps "$STAGE/nextspace-j"; echo $FRAMEWORKS_RUN_DEPS $APPS_RUN_DEPS) | deplist)" \
  "NEXTSPACE-J desktop: frameworks and applications" \
  "Login window, Workspace (file viewer, Dock and window manager), Preferences, Terminal, TextEdit and the other NEXTSPACE applications, with Japanese localization."
# The input method: nextspace-j-input (amd64), else fcitx5 + Mozc
if [ -n "$WITH_NBIME" ]; then
  JA_INPUT_DEPS="nextspace-j-input $V"
  JA_DEPS=$(echo $JAPANESE_DEPS | tr ' ' '\n' | grep -v '^fcitx5\|^im-config$')
  JA_INPUT_DESC="Japanese input in GNUstep, GTK, Qt and XIM applications with Mozc or Mozlumi"
else
  JA_INPUT_DEPS="" JA_DEPS=$JAPANESE_DEPS JA_INPUT_DESC="fcitx5 + Mozc inline input"
fi
make_deb nextspace-j-ja \
  "nextspace-j-core $V, python3, unattended-upgrades, libcap2-bin, ${JA_INPUT_DEPS:+$JA_INPUT_DEPS, }$( (shlib_deps "$STAGE/nextspace-j-ja"; echo $JA_DEPS $TRAY_DEPS) | deplist)" \
  "NEXTSPACE-J Japanese environment" \
  "Session scripts and the first login settings of NEXTSPACE-J: Japanese UI and fonts, $JA_INPUT_DESC, a Qt style in NEXTSPACE's look, input mode, volume, network and Bluetooth in the Dock, NetworkManager for the network, BlueZ for Bluetooth, fontconfig fonts for NEXTSPACE, time zone changes from Preferences, automatic security updates."
if [ -n "$WITH_NBIME" ]; then
  # (the Qt 5 and 6 plugins and the GTK 4 module are for the ones
  # installed: no dependency on Qt or GTK 4)
  make_deb nextspace-j-input \
    "nextspace-j-core $V, python3, $(shlib_deps "$STAGE/nextspace-j-input" | grep -v '^libqt[56]\|^libgtk-4' | deplist)" \
    "NEXTSPACE-J Japanese input (Mozc, Mozlumi)" \
    "NBInputMethod: Japanese input in GNUstep, GTK 3/4, Qt 5/6 and XIM applications (xterm, Emacs, Tk, Java, GTK 2, the dockapps) without fcitx5. Its conversion engines are Mozc 3.33 and Mozlumi (Mozc with romaji typo fixes and a larger dictionary), chosen in the tray or in Preferences (Japanese Input, also the keys, the user dictionary and the applications left out); only the one in use runs. See /usr/share/doc/nextspace-j-input for the licenses of their dictionaries."
fi
make_deb nextspace-j-extra \
  "nextspace-j $V, $( (shlib_deps "$STAGE/nextspace-j-extra"; echo $EXTRA_APPS_RUN_DEPS) | deplist)" \
  "NEXTSPACE-J extra applications" \
  "Applications ported from GNUstep Desktop (gs-desktop) with Japanese localization, WebBrowser, and the Firefox.app, Chromium.app and VirtManager.app wrappers."
make_deb nextspace-j-bootsplash \
  "$( (shlib_deps "$STAGE/nextspace-j-bootsplash"; echo systemd) | deplist)" \
  "NEXTSPACE-J boot screen" \
  "Boot screens in the manner of a NeXT computer's start: Testing system... from GRUB, Loading from disk... once the display driver is up, then the NEXTSPACE panel with a progress bar until the login window, drawn on the framebuffer by a small program (no plymouth). The bar fills in the time the last start took. Only with bootsplash on the kernel command line (not splash, which starts plymouth), which the package adds to the GRUB settings."
make_deb nextspace-j-dockapps \
  "nextspace-j $V, $( (shlib_deps "$STAGE/nextspace-j-dockapps"; echo $DOCKAPP_PKGS) | deplist)" \
  "NEXTSPACE-J dockapps" \
  "Window Maker dockapps as /Applications/Dockapps/*.app for the NEXTSPACE Dock."
if [ "$ARCH" = amd64 ]; then
  make_deb nextspace-j-apple-bt-dkms \
    "dkms, linux-headers-amd64" \
    "NEXTSPACE-J: Bluetooth of Intel Macs with a UART chip (DKMS)" \
    "apple-bt-serdev makes the Broadcom Bluetooth (ACPI BCM2E7C) of the 12-inch MacBooks and similar Intel Macs work: the kernel gives its UART to Apple's dummy SSDC device and powers the chip up with BT_WAKE low.  Built with DKMS for every kernel; it does nothing on other machines."
fi
rm -rf "$STAGE/nextspace-j-desktop"; mkdir -p "$STAGE/nextspace-j-desktop"
# Inspectan (Debian 13 and later; see INSPECTAN_SRC above)
INSPECTAN_DEPS="" INSPECTAN_DESC=""
if [ "$DEB" -ge 13 ]; then
  INSPECTAN_DEPS=", inspectan, inspectan-gnustep"
  INSPECTAN_DESC=" and the Inspectan tamper detection"
fi
# NetSurf (i386: old, slow machines; with NetSurf.app of nextspace-j-extra)
NETSURF_DEPS="" NETSURF_DESC=""
if [ "$ARCH" = i386 ]; then
  NETSURF_DEPS=", netsurf-gtk"
  NETSURF_DESC=", the light NetSurf browser"
fi
make_deb nextspace-j-desktop \
  "nextspace-j $V, nextspace-j-ja $V, nextspace-j-extra $V, nextspace-j-dockapps $V, nextspace-j-bootsplash $V, firefox-esr, webext-ublock-origin-firefox, chromium$NETSURF_DEPS, whitegate (>= 0.4.0~), olaireky-nextspace$INSPECTAN_DEPS" \
  "NEXTSPACE-J desktop (all packages)" \
  "Installs the whole NEXTSPACE-J desktop: NEXTSPACE with Japanese localization and input, extra applications, dockapps, Firefox and Chromium$NETSURF_DESC, the WhiteGate personal firewall with Olaireky (which app sent and received how much)$INSPECTAN_DESC."
info "Done: $OUT"
