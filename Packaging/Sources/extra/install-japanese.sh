#!/bin/bash
#
# NEXTSPACE (japanese branch): one-step build & install for Debian.
# Called by Packaging/Debian13/install.sh (trixie, amd64 or arm64) and
# Packaging/Debian12_x86/install.sh (bookworm, i386) with NS_DEBIAN set to
# the Debian major version; the package list is Packaging/Sources/debian-$NS_DEBIAN.deps.sh.
#
# Runs, in order, the stages below.  Each stage calls the existing scripts in
# Packaging/Sources (which stay the reference for building each component).
#
#   deps      apt pin for Debian's GNUstep + all build/runtime packages
#   core      libdispatch, CoreFoundation, libobjc2, gnustep-make, libwraster,
#             libs-base, libs-gui (+ Japanese strings, inline input patch),
#             libs-back                        (Packaging/Sources/0..7_*.sh)
#   nextspace Frameworks and applications (Login, Workspace, Preferences...)
#                                              (Packaging/Sources/8, 9_*.sh)
#   extra     Applications/Extra: gs-desktop apps, WebBrowser, browser wrappers
#   system    root profile (setup_user_home.sh as root), sudoers rule for
#             time zone changes, input method environment
#   user      home directory for the user running this script: NEXTSPACE
#             profile, Japanese UI and fonts, inline input, fcitx5 XIM,
#             tray (wmsystemtray, volume, network, Bluetooth) autostart
#
#   userfiles the user's session scripts only (nextspace-autostart,
#             nextspace-logout, nextspace-wm-setup) and the fonts; preferences
#             are left alone (part of "user")
#
# Usage:  ./install.sh                 run all stages
#         ./install.sh --update        after "git pull": update an installed
#                                      system (deps, core only when its sources
#                                      changed, nextspace, extra, system,
#                                      userfiles); the user's settings are kept
#         ./install.sh extra user      run only the given stages
#         ./install.sh --from extra    run from a stage to the end
#         ./install.sh --list          list stages
# Run as the normal user who will use NEXTSPACE (sudo is used when needed).

set -e

STAGES="deps core nextspace extra system user"
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
SRC="$ROOT/Packaging/Sources"
# The commit the core stage was last built from (decides whether --update
# rebuilds the core libraries)
CORE_COMMIT_FILE=/var/lib/nextspace-j/core-commit
# WhiteGate, built from source by the system stage when it is not installed
# (WHITEGATE_SRC: a checkout to use instead of ~/src/whitegate)
WHITEGATE_REPO=https://github.com/wainohito/whitegate.git
WHITEGATE_SRC_DIR=${WHITEGATE_SRC:-$HOME/src/whitegate}
WHITEGATE_COMMIT_FILE=/var/lib/nextspace-j/whitegate-commit
# Inspectan (tamper detection), likewise (Debian 13 and later; INSPECTAN_SRC:
# a checkout to use instead of ~/src/inspectan)
INSPECTAN_REPO=https://github.com/wainohito/inspectan.git
# Olaireky (which app sent and received how much; reads what WhiteGate 0.3.0
# and later records): Olaireky.app from its newest release tag
# (OLAIREKY_SRC: a checkout to use instead of ~/src/olaireky)
OLAIREKY_REPO=https://github.com/wainohito/olaireky.git
OLAIREKY_SRC_DIR=${OLAIREKY_SRC:-$HOME/src/olaireky}
OLAIREKY_COMMIT_FILE=/var/lib/nextspace-j/olaireky-commit
INSPECTAN_SRC_DIR=${INSPECTAN_SRC:-$HOME/src/inspectan}
INSPECTAN_COMMIT_FILE=/var/lib/nextspace-j/inspectan-commit
# Sources of the core stage
CORE_PATHS="Libraries OS Packaging/Sources/0_* Packaging/Sources/1_* Packaging/Sources/2_*
            Packaging/Sources/3_* Packaging/Sources/4_* Packaging/Sources/5_*
            Packaging/Sources/6_* Packaging/Sources/7_* Packaging/environment.sh
            Packaging/functions.sh Packaging/RedHat/SPECS"
EXTRA_DIR="$ROOT/Packaging/Sources/extra"

# A system on UTC gets a time zone in the system stage (asked; Asia/Tokyo by
# default): NS_TIMEZONE=<zone> or NS_TIMEZONE=keep answers it in advance.
#
# Non-interactive runs can set SUDO_ASKPASS: every sudo (also in the /bin/sh
# component scripts, which do not see bash functions) then uses "sudo -A"
# through a wrapper put first in PATH.
if [ -n "$SUDO_ASKPASS" ]; then
  SUDO_WRAP=$(mktemp -d)
  printf '#!/bin/sh\nexec /usr/bin/sudo -A "$@"\n' > "$SUDO_WRAP/sudo"
  chmod 755 "$SUDO_WRAP/sudo"
  export PATH="$SUDO_WRAP:$PATH"
  trap 'rm -rf "$SUDO_WRAP"' EXIT
fi

info() { printf '\n\033[1;33m==== %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" != 0 ] || die "Run this script as a normal user, not as root (it uses sudo)."
. /etc/os-release
[ -n "$NS_DEBIAN" ] || die "Run Packaging/Debian13/install.sh or Packaging/Debian12_x86/install.sh."
[ "$ID" = debian ] && [ "${VERSION_ID%%.*}" = "$NS_DEBIAN" ] || die "This script is for Debian $NS_DEBIAN (found $PRETTY_NAME)."
if [ -n "$NS_ARCH" ] && [ "$(dpkg --print-architecture)" != "$NS_ARCH" ]; then
  die "This script is for $NS_ARCH (found $(dpkg --print-architecture))."
fi

# Keep a log of everything (appended, so re-runs and --from resumes stay in
# one file).  sudo asks for the password on the terminal, not through the log.
LOG="$HOME/nextspace-install.log"
exec > >(tee -a "$LOG") 2>&1
echo "==== $(date '+%F %T') install.sh (Debian $NS_DEBIAN) $*  (log: $LOG)"

#---------------------------------------------------------------- stages
stage_deps() {
  info "Keep Debian's GNUstep packages away (apt pin)"
  sudo install -m 644 "$EXTRA_DIR/apt-preferences-nextspace" /etc/apt/preferences.d/nextspace

  info "Install build and runtime packages"
  . "$SRC/debian-$NS_DEBIAN.deps.sh"
  sudo apt-get update
  # shellcheck disable=SC2086
  sudo apt-get install -y $BUILD_TOOLS $RUNTIME_DEPS $GNUSTEP_MAKE_DEPS $RUNTIME_RUN_DEPS \
       $WRASTER_DEPS $WRASTER_RUN_DEPS $GNUSTEP_BASE_DEPS $GNUSTEP_BASE_RUN_DEPS \
       $GNUSTEP_GUI_DEPS $GNUSTEP_GUI_RUN_DEPS $BACK_ART_DEPS $BACK_ART_RUN_DEPS \
       $FRAMEWORKS_BUILD_DEPS $FRAMEWORKS_RUN_DEPS $APPS_BUILD_DEPS $APPS_RUN_DEPS \
       $JAPANESE_DEPS $TRAY_DEPS $EXTRA_APPS_BUILD_DEPS $EXTRA_APPS_RUN_DEPS \
       $WHITEGATE_BUILD_DEPS $WHITEGATE_RUN_DEPS

  info "Window Maker dockapps (Applications/Extra/Dockapps/dockapps.list)"
  # shellcheck disable=SC2046
  sudo apt-get install -y $DOCKAPPS_BUILD_DEPS $(awk -F'|' '!/^#/ && $4 ~ /deb:/ \
       {sub(/.*deb:/, "", $4); gsub(/ /, "", $4); print $4}' "$ROOT/Applications/Extra/Dockapps/dockapps.list")

  info "Install security updates (Firefox, Chromium, ...) automatically"
  sudo apt-get install -y unattended-upgrades
  sudo install -m 644 "$EXTRA_DIR/apt-20auto-upgrades" /etc/apt/apt.conf.d/20auto-upgrades
}

run_sources() {
  # The component scripts expect to be run from Packaging/Sources.
  for s in "$@"; do
    info "Packaging/Sources/$s"
    (cd "$SRC" && ./"$s") || die "$s failed"
  done
}

stage_core() {
  run_sources 0_build_libdispatch.sh 1_build_libcorefoundation.sh 2_build_libobjc2.sh \
              3_build_core.sh 3_build_tools-make.sh 4_build_libwraster.sh \
              5_build_libs-base.sh 6_build_libs-gui.sh 7_build_libs-back.sh
  if commit=$(git -C "$ROOT" rev-parse HEAD 2>/dev/null); then
    sudo mkdir -p "$(dirname "$CORE_COMMIT_FILE")"
    echo "$commit" | sudo tee "$CORE_COMMIT_FILE" >/dev/null
  fi
}

# --update: does the core need rebuilding? (no record, or its sources
# changed since the recorded commit)
core_changed() {
  local old
  old=$(cat "$CORE_COMMIT_FILE" 2>/dev/null) || return 0
  git -C "$ROOT" cat-file -e "$old^{commit}" 2>/dev/null || return 0
  # shellcheck disable=SC2086
  ! (cd "$ROOT" && git diff --quiet "$old" HEAD -- $CORE_PATHS)
}

stage_nextspace() {
  run_sources 8_build_Frameworks.sh 9_build_Applications.sh
}

stage_extra() {
  info "Applications/Extra"
  "$ROOT/Applications/Extra/build.sh"
}

# WhiteGate from its newest release tag, when no package has it: the
# daemon, whitegatectl and the Qt windows, at the paths of the whitegate
# package (migrate-to-apt.sh's package takes them over).  Rebuilt by
# --update when there is a new tag.
install_whitegate() {
  local src=$WHITEGATE_SRC_DIR tag commit build
  if dpkg -s whitegate >/dev/null 2>&1; then
    echo "WhiteGate: the whitegate package is installed (apt updates it)."
    return
  fi
  if [ -z "$WHITEGATE_BUILD_DEPS" ]; then
    echo "WhiteGate: not built by install.sh on Debian $NS_DEBIAN."
    return
  fi
  if [ -x /usr/bin/whitegate ] && [ ! -f "$WHITEGATE_COMMIT_FILE" ]; then
    echo "WhiteGate: installed in another way (left as it is)."
    return
  fi
  info "WhiteGate: personal firewall ($WHITEGATE_REPO)"
  if [ -d "$src/.git" ]; then
    git -C "$src" fetch -q --tags || echo "WhiteGate: no new tags (fetch failed)"
  else
    mkdir -p "$(dirname "$src")"
    git clone -q "$WHITEGATE_REPO" "$src"
  fi
  tag=$(git -C "$src" tag -l 'v*' --sort=-v:refname | head -1)
  [ -n "$tag" ] || die "WhiteGate: no release tag in $src"
  commit=$(git -C "$src" rev-parse "$tag^{commit}")
  if [ -x /usr/bin/whitegate ] && [ "$(cat "$WHITEGATE_COMMIT_FILE" 2>/dev/null)" = "$commit" ]; then
    echo "WhiteGate $tag: up to date."
    return
  fi
  # Built from the tag's files (the checkout itself is left as it is)
  build=$(mktemp -d)
  git -C "$src" archive "$tag" | tar -x -C "$build"
  meson setup "$build/_build" "$build" --prefix=/usr --buildtype=release -Dui=true >/dev/null ||
    die "WhiteGate: meson setup failed"
  meson compile -C "$build/_build" >/dev/null || die "WhiteGate: build failed"
  sudo meson install -C "$build/_build" --no-rebuild --quiet || die "WhiteGate: install failed"
  rm -rf "$build"
  sudo mkdir -p "$(dirname "$WHITEGATE_COMMIT_FILE")"
  echo "$commit" | sudo tee "$WHITEGATE_COMMIT_FILE" >/dev/null
  sudo systemctl daemon-reload
  sudo systemctl reload dbus 2>/dev/null || true
  sudo systemctl enable whitegated
  sudo systemctl restart whitegated
  echo "WhiteGate $tag installed: $(whitegatectl status 2>/dev/null | head -1)"
}

# Inspectan from its newest release tag, when no package from apt has it:
# packages made by Packaging/deb/build-inspectan.sh (inspectan and
# Inspectan.app linked against this NEXTSPACE-J's GNUstep), installed with
# apt (ClamAV comes as their Recommends).  Rebuilt by --update when there
# is a new tag or NEXTSPACE-J's GNUstep has another ABI.
install_inspectan() {
  local src=$INSPECTAN_SRC_DIR tag commit abi build
  if [ "$NS_DEBIAN" -lt 13 ]; then
    echo "Inspectan: Debian 13 and later only."
    return
  fi
  if dpkg -s inspectan >/dev/null 2>&1 && [ ! -f "$INSPECTAN_COMMIT_FILE" ]; then
    echo "Inspectan: the inspectan package is installed (apt updates it)."
    return
  fi
  info "Inspectan: tamper detection ($INSPECTAN_REPO)"
  if [ -d "$src/.git" ]; then
    git -C "$src" fetch -q --tags || echo "Inspectan: no new tags (fetch failed)"
  else
    mkdir -p "$(dirname "$src")"
    git clone -q "$INSPECTAN_REPO" "$src"
  fi
  tag=$(git -C "$src" tag -l 'v*' --sort=-v:refname | head -1)
  [ -n "$tag" ] || die "Inspectan: no release tag in $src"
  commit=$(git -C "$src" rev-parse "$tag^{commit}")
  abi=$(/sbin/ldconfig -p | sed -n 's/^[[:space:]]*libgnustep-base\.so\.\([0-9][0-9.]*\) .*/\1/p' | head -1)
  if dpkg -s inspectan-gnustep >/dev/null 2>&1 &&
     [ "$(cat "$INSPECTAN_COMMIT_FILE" 2>/dev/null)" = "$commit $abi" ]; then
    echo "Inspectan $tag: up to date."
    return
  fi
  # Built from the tag's files (the checkout itself is left as it is)
  build=$(mktemp -d)
  git -C "$src" archive --prefix=src/ "$tag" | tar -x -C "$build"
  "$ROOT/Packaging/deb/build-inspectan.sh" "$build/src" "$build/out" || die "Inspectan: build failed"
  sudo apt-get install -y "$build"/out/inspectan_*.deb "$build"/out/inspectan-gnustep_*.deb ||
    die "Inspectan: install failed"
  rm -rf "$build"
  sudo mkdir -p "$(dirname "$INSPECTAN_COMMIT_FILE")"
  echo "$commit $abi" | sudo tee "$INSPECTAN_COMMIT_FILE" >/dev/null
  echo "Inspectan $tag installed (the first scan is offered at the next login)."
}

# Olaireky.app from its newest release tag, when no package has it: built
# with the GNUstep of this NEXTSPACE-J and installed in /Applications.
# Rebuilt by --update when there is a new tag or another GNUstep ABI.
install_olaireky() {
  local src=$OLAIREKY_SRC_DIR tag commit abi build
  if dpkg -s olaireky-nextspace >/dev/null 2>&1 || dpkg -s olaireky-gnustep >/dev/null 2>&1; then
    echo "Olaireky: the olaireky-nextspace package is installed (apt updates it)."
    return
  fi
  if [ -d /Applications/Olaireky.app ] && [ ! -f "$OLAIREKY_COMMIT_FILE" ]; then
    echo "Olaireky: installed in another way (left as it is)."
    return
  fi
  info "Olaireky: which app sent and received how much ($OLAIREKY_REPO)"
  if [ -d "$src/.git" ]; then
    git -C "$src" fetch -q --tags || echo "Olaireky: no new tags (fetch failed)"
  else
    mkdir -p "$(dirname "$src")"
    git clone -q "$OLAIREKY_REPO" "$src"
  fi
  tag=$(git -C "$src" tag -l 'v*' --sort=-v:refname | head -1)
  [ -n "$tag" ] || die "Olaireky: no release tag in $src"
  commit=$(git -C "$src" rev-parse "$tag^{commit}")
  abi=$(/sbin/ldconfig -p | sed -n 's/^[[:space:]]*libgnustep-base\.so\.\([0-9][0-9.]*\) .*/\1/p' | head -1)
  if [ -d /Applications/Olaireky.app ] &&
     [ "$(cat "$OLAIREKY_COMMIT_FILE" 2>/dev/null)" = "$commit $abi" ]; then
    echo "Olaireky $tag: up to date."
    return
  fi
  # Built from the tag's files (the checkout itself is left as it is)
  build=$(mktemp -d)
  git -C "$src" archive "$tag" gnustep | tar -x -C "$build"
  (cd "$build/gnustep" && . /Developer/Makefiles/GNUstep.sh &&
     make CC=clang OBJC=clang GNUSTEP_INSTALLATION_DOMAIN=LOCAL >/dev/null &&
     sudo -E sh -c '. /Developer/Makefiles/GNUstep.sh && make install CC=clang OBJC=clang GNUSTEP_INSTALLATION_DOMAIN=LOCAL >/dev/null') ||
    die "Olaireky: build failed"
  rm -rf "$build"
  sudo mkdir -p "$(dirname "$OLAIREKY_COMMIT_FILE")"
  echo "$commit $abi" | sudo tee "$OLAIREKY_COMMIT_FILE" >/dev/null
  echo "Olaireky $tag installed (/Applications/Olaireky.app)."
}

# System time zone.  The NEXTSPACE-J installer (ISO) sets Asia/Tokyo with its
# preseed; a Debian installed otherwise (a cloud or VM image, debootstrap,
# the installer without the preseed) can be left on UTC.  Then GNUstep
# applications, which take the user's "Local Time Zone" (copied from
# /etc/localtime at the first login, see /etc/profile.d/nextspace.sh), and
# the other programs (clock dockapps, date) would show UTC.  On UTC, ask
# for the zone, Asia/Tokyo by default (without a terminal: Asia/Tokyo).
# NS_TIMEZONE=<zone> sets that zone without asking, NS_TIMEZONE=keep keeps
# UTC.  Not done by --update: a UTC kept on purpose stays.
setup_timezone() {
  local cur new ans u
  cur=$(timedatectl show -p Timezone --value 2>/dev/null)
  [ -n "$cur" ] || cur=$(readlink -f /etc/localtime 2>/dev/null | sed -n 's,.*/zoneinfo/,,p')
  case "$cur" in
    ""|UTC|Etc/UTC|Universal|Etc/Universal|Zulu|Etc/Zulu|GMT|Etc/GMT) ;;
    *) return 0 ;;
  esac
  new=${NS_TIMEZONE:-}
  [ "$new" = keep ] && return 0
  if [ -z "$new" ]; then
    new=Asia/Tokyo
    if [ -t 0 ]; then
      printf '\nThe system time zone is %s.\n' "${cur:-not set}"
      printf 'Time zone to use (Enter: %s, "keep": keep %s): ' "$new" "${cur:-it}"
      read -r ans || ans=
      case "$ans" in
        "") ;;
        keep) return 0 ;;
        *) new=$ans ;;
      esac
    fi
  fi
  case "$new" in
    *..*|-*|/*) echo "Not a time zone name: $new (kept ${cur:-not set})"; return 0 ;;
  esac
  if [ ! -f "/usr/share/zoneinfo/$new" ]; then
    echo "Unknown time zone: $new (kept ${cur:-not set}; see timedatectl list-timezones)"
    return 0
  fi
  info "System time zone: $new (was ${cur:-not set})"
  if ! sudo timedatectl set-timezone "$new" 2>/dev/null; then
    sudo ln -sf "/usr/share/zoneinfo/$new" /etc/localtime
    echo "$new" | sudo tee /etc/timezone >/dev/null
  fi
  # This user's "Local Time Zone" copied from the old zone at a first login
  # follows the system (one chosen in Preferences is left alone; Login
  # gives it to the session as TZ when it differs from the system's)
  if [ -x /Library/bin/defaults ]; then
    u=$(/Library/bin/defaults read NSGlobalDomain "Local Time Zone" 2>/dev/null | awk '{print $NF}' | tr -d "'")
    case "$u" in
      UTC|Etc/UTC|Universal|Etc/Universal|Zulu|Etc/Zulu|GMT|Etc/GMT|"$cur")
        [ -n "$u" ] && /Library/bin/defaults write NSGlobalDomain "Local Time Zone" "$new" ;;
    esac
  fi
}

stage_system() {
  install_whitegate
  install_olaireky
  install_inspectan

  info "NEXTSPACE profile for root (Login.app runs as root)"
  (cd "$SRC" && sudo -H ./setup_user_home.sh)

  [ -n "$update" ] || setup_timezone

  info "Time zone changes from Preferences without a password (sudo group)"
  sudo install -D -m 755 "$EXTRA_DIR/nextspace-timezone-helper" /usr/NextSpace/bin/nextspace-timezone-helper
  sudo install -m 440 -o root -g root "$EXTRA_DIR/nextspace-timezone.sudoers" \
       /etc/sudoers.d/nextspace-timezone
  sudo visudo -c -f /etc/sudoers.d/nextspace-timezone

  info "Login window settings from Preferences without a password (sudo group)"
  sudo install -D -m 755 "$EXTRA_DIR/nextspace-login-setting" /usr/NextSpace/bin/nextspace-login-setting
  sudo install -m 440 -o root -g root "$EXTRA_DIR/nextspace-login-setting.sudoers" \
       /etc/sudoers.d/nextspace-login-setting
  sudo visudo -c -f /etc/sudoers.d/nextspace-login-setting

  info "systemd-tmpfiles: GNUstep's directories in /tmp are not cleaned"
  sudo install -D -m 644 "$EXTRA_DIR/tmpfiles-nextspace-j.conf" /etc/tmpfiles.d/nextspace-j.conf
  if [ "$NS_DEBIAN" -ge 13 ]; then
    info "systemd-tmpfiles: /tmp and /var/tmp are not cleaned by age (as in Debian 12)"
    sudo install -D -m 644 "$EXTRA_DIR/tmpfiles-tmp.conf" /etc/tmpfiles.d/tmp.conf
  fi

  info "systemd: stop timeout 15 s (shutdown no longer waits 1 min 30 s)"
  for d in system user; do
    sudo install -D -m 644 "$EXTRA_DIR/systemd-timeout.conf" \
         /etc/systemd/$d.conf.d/nextspace-timeout.conf
  done
  if [ "$NS_DEBIAN" -ge 13 ]; then
    info "ClamAV (Inspectan): database updates once at boot and daily, not also the daemon"
    for u in clamav-freshclam clamav-freshclam-once inspectan-firstboot; do
      sudo install -D -m 644 "$EXTRA_DIR/$u-nextspace-j.conf" \
           /etc/systemd/system/$u.service.d/nextspace-j.conf
    done
  fi
  sudo systemctl daemon-reexec
  sudo systemctl try-restart clamav-freshclam.service 2>/dev/null || true
  sudo systemctl reset-failed clamav-freshclam.service 2>/dev/null || true

  info "Login's settings: root's only (they hold commands root executes)"
  if [ -d /usr/NextSpace/Preferences ]; then
    sudo chown -R root:root /usr/NextSpace/Preferences
    sudo chmod 755 /usr/NextSpace/Preferences
    sudo find /usr/NextSpace/Preferences -type f -exec chmod 644 {} +
  fi

  info "System Update (Workspace > Info > System Update): apt without a password (sudo group)"
  sudo install -m 755 "$EXTRA_DIR/nextspace-update-helper" /usr/NextSpace/bin/nextspace-update-helper
  sudo install -m 755 "$EXTRA_DIR/nextspace-update-check" /usr/NextSpace/bin/nextspace-update-check
  sudo install -m 440 -o root -g root "$EXTRA_DIR/nextspace-update.sudoers" \
       /etc/sudoers.d/nextspace-update
  sudo visudo -c -f /etc/sudoers.d/nextspace-update

  info "Qt applications (WhiteGate's windows) in NEXTSPACE's look"
  pkg-config --exists Qt6Widgets || sudo apt-get install -y qt6-base-dev
  make -s -C "$EXTRA_DIR/qt-style" clean
  make -s -C "$EXTRA_DIR/qt-style"
  sudo make -s -C "$EXTRA_DIR/qt-style" install
  make -s -C "$EXTRA_DIR/qt-style" clean
  grep -q "^QT_STYLE_OVERRIDE=" /etc/environment ||
    echo "QT_STYLE_OVERRIDE=nextspace" | sudo tee -a /etc/environment >/dev/null

  info "Session scripts for new users (Login.app's default session)"
  sudo install -m 755 "$EXTRA_DIR/nextspace-autostart" /usr/NextSpace/bin/nextspace-autostart
  sudo install -m 755 "$EXTRA_DIR/nextspace-logout" /usr/NextSpace/bin/nextspace-logout
  sudo install -m 755 "$EXTRA_DIR/nextspace-user-setup" /usr/NextSpace/bin/nextspace-user-setup
  sudo install -m 755 "$EXTRA_DIR/wm-setup.py" /usr/NextSpace/bin/nextspace-wm-setup
  sudo install -D -m 644 "$EXTRA_DIR/fcitx5-xim.conf" /etc/xdg/fcitx5/conf/xim.conf

  if [ -x /usr/bin/whitegate ]; then
    info "WhiteGate: WhiteGate.app may change its settings; first rules for NextSpace-J's apps"
    sudo mkdir -p /etc/whitegate/defaults.d
    grep -qx /Applications/WhiteGate.app/WhiteGate /etc/whitegate/trusted-programs 2>/dev/null ||
      echo /Applications/WhiteGate.app/WhiteGate | sudo tee -a /etc/whitegate/trusted-programs >/dev/null
    sudo install -m 644 "$EXTRA_DIR/whitegate-50-nextspace-j.json" /etc/whitegate/defaults.d/50-nextspace-j.json
  fi

  info "Fonts: nextspace-fonts makes fontconfig's fonts usable in NEXTSPACE"
  sudo install -m 755 "$EXTRA_DIR/nextspace-fonts" /usr/local/bin/nextspace-fonts
  sudo install -m 644 "$EXTRA_DIR/apt-99nextspace-fonts" /etc/apt/apt.conf.d/99nextspace-fonts

  info "fcitx5 for all applications (/etc/environment)"
  for kv in XMODIFIERS=@im=fcitx GTK_IM_MODULE=fcitx QT_IM_MODULE=fcitx; do
    grep -q "^${kv%%=*}=" /etc/environment 2>/dev/null || echo "$kv" | sudo tee -a /etc/environment >/dev/null
  done
  sudo ldconfig
}

# Session scripts in ~/.local/bin (no settings)
install_user_scripts() {
  mkdir -p "$HOME/.local/bin" "$HOME/.local/state/nextspace"
  install -m 755 "$EXTRA_DIR/wm-setup.py" "$HOME/.local/bin/nextspace-wm-setup"
  install -m 755 "$EXTRA_DIR/nextspace-autostart" "$HOME/.local/bin/nextspace-autostart"
  install -m 755 "$EXTRA_DIR/nextspace-logout" "$HOME/.local/bin/nextspace-logout"
  install -m 755 "$EXTRA_DIR/nextspace-user-setup" "$HOME/.local/bin/nextspace-user-setup"
  install -m 755 "$EXTRA_DIR/nextspace-input-method" "$HOME/.local/bin/nextspace-input-method"
}

stage_userfiles() {
  info "Session scripts in $HOME/.local/bin (settings are kept)"
  install_user_scripts
  # Installed before nextspace-user-setup existed: the settings were made by
  # the user stage; nextspace-autostart must not make them again.
  touch "$HOME/.local/state/nextspace/user-setup-done"
  info "Fonts installed on the system (fontconfig) -> ~/Library/Fonts"
  /usr/local/bin/nextspace-fonts -v || true
}

stage_user() {
  info "NEXTSPACE profile in $HOME"
  (cd "$SRC" && ./setup_user_home.sh)

  info "Japanese UI, fonts, inline input, Dock and window manager (nextspace-user-setup)"
  install_user_scripts
  if pgrep -u "$(id -u)" -x Workspace >/dev/null; then
    # The WM would overwrite its state at logout: apply at the next login
    # (nextspace-autostart, before Workspace starts).
    "$HOME/.local/bin/nextspace-user-setup" --no-wm
    echo "NEXTSPACE is running: window manager settings will be applied at the next login."
  else
    "$HOME/.local/bin/nextspace-user-setup"
  fi

  info "fcitx5: XIM on-the-spot style"
  mkdir -p "$HOME/.config/fcitx5/conf"
  cp "$EXTRA_DIR/fcitx5-xim.conf" "$HOME/.config/fcitx5/conf/xim.conf"

  info "Session: the input method, tray icons (wmsystemtray, volume, network, Bluetooth)"
  local login="$HOME/Library/Preferences/.NextSpace/Login"
  mkdir -p "$(dirname "$login")"
  [ -f "$login" ] && cp -p "$login" "$login.before-install"
  cat > "$login" <<EOF
{
  LoginHook = "";
  SessionScript = (
    ("/usr/NextSpace/bin/gnustep-services", "start"),
    ("$HOME/.local/bin/nextspace-input-method"),
    ("$HOME/.local/bin/nextspace-autostart"),
    ("/usr/NextSpace/Apps/Workspace.app/Workspace"),
    ("/usr/NextSpace/bin/gnustep-services", "stop")
  );
  LogoutHook = "$HOME/.local/bin/nextspace-logout";
}
EOF
  echo "Done. Log in to NEXTSPACE (or log out and in again) to use it."
}

#---------------------------------------------------------------- main
run=""
update=""
case "$1" in
  --list) echo "$STAGES userfiles"; exit 0 ;;
  --update)
    update=1
    if core_changed; then
      run="deps core nextspace extra system userfiles"
    else
      run="deps nextspace extra system userfiles"
      echo "Core libraries unchanged since $(cut -c1-8 "$CORE_COMMIT_FILE"): core stage skipped."
    fi ;;
  --from)
    [ -n "$2" ] || die "--from needs a stage"
    on=""; for s in $STAGES; do [ "$s" = "$2" ] && on=1; [ -n "$on" ] && run="$run $s"; done
    [ -n "$run" ] || die "unknown stage: $2" ;;
  "") run="$STAGES" ;;
  *) for s in "$@"; do case " $STAGES userfiles " in *" $s "*) run="$run $s" ;; *) die "unknown stage: $s" ;; esac; done ;;
esac

echo "Stages to run:$run"
for s in $run; do "stage_$s"; done
info "All done:$run"
if [ -n "$update" ]; then
  echo "Updated to $(git -C "$ROOT" log -1 --format='%h %s' 2>/dev/null)."
  echo "Log out and log in again to use the new Workspace and applications."
fi
echo "Log of this installation: $LOG"
echo "You can delete it after logging in to NEXTSPACE successfully:  rm $LOG"
