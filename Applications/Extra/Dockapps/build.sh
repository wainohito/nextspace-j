#!/bin/bash
# Window Maker dockapps for NEXTSPACE: /Applications/Dockapps/<name>.app
#
# 1. builds the dockapps in src/ (not in Debian, or Debian's source changed
#    for NEXTSPACE: see src/<name>/ORIGIN) and installs them into
#    /usr/local/bin (/Library/bin in the package);
# 2. makes one .app per dockapps.list entry: Workspace shows them with an
#    icon, a double click starts the dockapp, and an .app dragged into the
#    Dock is attached to the running dockapp (the wrapper's executable is
#    named after the dockapp's WM_CLASS).  Autolaunch at login is set in
#    Workspace Preferences > Dock.
#
# The Debian dockapps (source "deb:" in dockapps.list) are installed by
# install.sh (deps stage); entries whose program is missing are skipped.
# Usage: ./build.sh            (asks for sudo when installing)
#        DESTDIR=/path ./build.sh   install into a staging directory (package);
#                                   the programs then go to /Library/bin
set -e
cd "$(dirname "$0")"
HERE=$(pwd)
if [ -n "$DESTDIR" ]; then
  BINDIR=/Library/bin      # a package must not use /usr/local
  SUDO=""
else
  BINDIR=/usr/local/bin
  SUDO=sudo
fi
PREFIX=${BINDIR%/bin}
# programs of src/ that are started through a script in $BINDIR (gtk3_shim,
# fix_shim) go here, and their data into $DATADIR
LIBEXEC=$PREFIX/lib/dockapps
DATADIR=$PREFIX/share/dockapps
DEST=/Applications/Dockapps
CC=gcc
BUILD=$(mktemp -d)
trap 'rm -rf "$BUILD"' EXIT

#---------------------------------------------------------------- 1. build
build() {  # name: build a copy of src/<name> in $BUILD, print the binary path
  local n=$1 b="$BUILD/src/$1"
  mkdir -p "$BUILD/src"
  cp -r "src/$n" "$b"
  (
    cd "$b"
    case $n in
      cputnik)   make CC=$CC ;;
      wmbluecpu) make CC=$CC ;;
      wmamixer)  $CC -O2 wmamixer.c -Wall -lm -lXpm -lXext -lX11 -lasound -o wmamixer ;;
      wmbtmon)   make CC=$CC ;;   # NEXTSPACE-J's own (Bluetooth)
      # NEXTSPACE-J's own (temperatures); sensors.c is TempMon.app's
      wmtempmon) make CC=$CC TEMPMON="$HERE/../TempMon" ;;
      # The generated autotools files are in src/ (its configure.in is too old
      # for today's automake); git does not keep file times, so make them
      # newer than their inputs or make tries to regenerate them.  Its
      # config.guess (2001) does not know aarch64 and others: use the system's.
      wmnetload) for f in config.guess config.sub; do
                   [ -f /usr/share/misc/$f ] && cp /usr/share/misc/$f .
                 done
                 find . \( -name configure -o -name aclocal.m4 -o -name Makefile.in \
                        -o -name config.h.in \) -exec touch {} + &&
                 CPPFLAGS=-I/usr/include/libdockapp ./configure -q && make ;;
      wmwifi)    autoreconf -fi && ./configure -q && make ;;
      # From Debian's source packages (src/<name>/ORIGIN says which, and
      # what was changed: see NEXTSPACE-J in them)
      bubblefishymon) make bubblefishymon STRIP=true \
                        CC="$CC -O2 -Wno-incompatible-pointer-types" ;;
      wmcliphist) make CC=$CC DATADIR="$DATADIR/wmcliphist" ;;
      wmget|wmmisc|wmpinboard|wmusic) autoreconf -fi && ./configure -q && make ;;
      # wmsystemtray: Debian 1.4+git20150508 with a scale for HiDPI (the tray
      # icons are asked for at the scaled size); see NEXTSPACE-J in it
      wmsystemtray) find . \( -name configure -o -name aclocal.m4 -o -name Makefile.in \
                          -o -name config.h.in \) -exec touch {} + &&
                    ./configure -q && make ;;
    esac
  ) > "$BUILD/$n.log" 2>&1 || { tail -20 "$BUILD/$n.log"; echo "$n: build failed" >&2; exit 1; }
}

# wmsystemtray is not a .app (Workspace starts it from the Dock), but its
# build in /usr/local/bin (/Library/bin) comes before Debian's in PATH
for n in $(awk -F'|' '!/^#/ && NF >= 4 && $4 ~ /src/ {gsub(/ /, "", $1); print $1}' dockapps.list) wmsystemtray; do
  echo "Building $n"
  build "$n"
  bin=$(find "$BUILD/src/$n" -type f -name "$n" -perm -u+x | head -1)
  [ -n "$bin" ] || { echo "$n: binary not found" >&2; exit 1; }
  # a GTK 3 program gets a script in $BINDIR (gtk3_shim below)
  if ldd "$bin" | grep -q 'libgtk-3\.so'; then
    $SUDO install -D -m 755 -s "$bin" "$DESTDIR$LIBEXEC/$n"
  else
    $SUDO install -D -m 755 -s "$bin" "$DESTDIR$BINDIR/$n"
  fi
  case $n in
    wmcliphist) for f in "$BUILD/src/$n"/icon/*.png "$BUILD/src/$n"/wmcliphistrc; do
                  $SUDO install -D -m 644 "$f" "$DESTDIR$DATADIR/wmcliphist/${f##*/}"
                done ;;
  esac
  # the manual of a program from Debian's source (no Debian package then);
  # man finds $PREFIX/share/man from $BINDIR in PATH
  man=$(find "$BUILD/src/$n" -name "$n.1" | head -1)
  if [ -f "$BUILD/src/$n/ORIGIN" ] && [ -n "$man" ]; then
    $SUDO install -D -m 644 "$man" "$DESTDIR$PREFIX/share/man/man1/$n.1"
  fi
done
# wmbutton's buttons when there is no ~/.wmbutton (see fix_shim)
for f in wmbutton/wmbutton.conf wmbutton/wmbutton.xpm; do
  $SUDO install -D -m 644 "$f" "$DESTDIR$DATADIR/$f"
done

#---------------------------------------------------------------- 2. .app
# A GTK 3 dockapp is started through a script of the same name in $BINDIR
# (before /usr/bin in PATH, so the Dock's own launches go through it too):
# - GDK_CORE_DEVICE_EVENTS=1: on a scaled screen the Dock draws the dockapp
#   itself and sends it the clicks as core events, which GTK 3 ignores when it
#   uses XInput 2;
# - HiDPI (unless "noscale"): on a scaled screen (Xft.dpi over 110) GTK draws
#   the dockapp at twice the size, icons and text at full resolution, and the
#   Dock (WM/dockappscale.c) shrinks it to the icon tile.  GTK takes 96 dpi
#   here (there is no XSETTINGS manager), so GDK_SCALE=2 doubles the text too.
gtk3_shim() {  # prog real-path [noscale]
  local scale_lines='dpi=$(xrdb -query 2>/dev/null | sed -n "s/^Xft\.dpi:[[:space:]]*\([0-9]*\).*/\1/p" | head -1)
if [ -z "$GDK_SCALE" ] && [ "${dpi:-96}" -gt 110 ]; then
  export GDK_SCALE=2
fi'
  [ "$3" = noscale ] && scale_lines="# its fixed-size picture gains nothing from GDK_SCALE"
  $SUDO mkdir -p "$DESTDIR$BINDIR"
  $SUDO tee "$DESTDIR$BINDIR/$1" >/dev/null <<EOF
#!/bin/bash
# $1: starts $2 (GTK 3) for NEXTSPACE; made by
# Applications/Extra/Dockapps/build.sh (see gtk3_shim there).
export GDK_CORE_DEVICE_EVENTS=1
$scale_lines
exec -a "$1" "$2" "\$@"
EOF
  $SUDO chmod 755 "$DESTDIR$BINDIR/$1"
}

# Debian dockapps that need a hand to work as they should are started
# through a script of the same name in $BINDIR too (before /usr/bin in PATH,
# as above, so that the Dock's own launches go through it as well):
# - wmdiskmon monitors only the partitions given with -p and shows "ERROR"
#   without one: given none, it is given the local disk file systems;
# - wmfsm shows the first 9 file systems of /etc/mtab, today mostly kernel
#   ones (/dev, securityfs, cgroup...) which push the disks out: without a
#   ~/.wmfsmrc, one is made that excludes those mounted from no device file
#   (the user's own file is left alone);
# - wmbattery writes "unknown battery state" to stderr (dockapps.log) every
#   two seconds on a computer without battery and AC adapter: dropped;
# - wmbutton's own buttons (/etc/wmbutton.conf) start programs NEXTSPACE
#   does not have (x-www-browser, xchat, gimp...): without a ~/.wmbutton
#   (and no -f), it gets NEXTSPACE's (wmbutton/ here: Terminal, TextEdit, the
#   File Viewer, HelpViewer...) with their pictures, /Library/bin in PATH.
# argv[0] stays the bare name: wmbattery takes its WM_CLASS from it.
fix_shim() {  # prog real-path
  local body
  case $1 in
    wmdiskmon) body='for a in "$@"; do
  case $a in -p|--partition) exec -a "$name" "$real" "$@" ;; esac
done
parts=()
for dev in $(df -P -l -x tmpfs -x devtmpfs -x efivarfs -x squashfs -x overlay 2>/dev/null |
             awk '\''NR > 1 && $1 ~ /^\// && !seen[$1]++ { print $1 }'\''); do
  parts+=(-p "$dev")
done
exec -a "$name" "$real" "${parts[@]}" "$@"' ;;
    wmfsm) body='rc=$HOME/.wmfsmrc
if [ ! -e "$rc" ]; then
  { echo "[exclude]"; awk '\''$1 !~ /^\// { print $2 }'\'' /proc/self/mounts | sort -u; } > "$rc"
fi
exec -a "$name" "$real" "$@"' ;;
    wmbattery) body='exec -a "$name" "$real" "$@" 2> >(exec grep --line-buffered -v -x "unknown battery state" >&2)' ;;
    wmbutton) body='for a in "$@"; do
  case $a in -f*) exec -a "$name" "$real" "$@" ;; esac
done
[ -e "$HOME/.wmbutton" ] && exec -a "$name" "$real" "$@"
export PATH="/Library/bin:$PATH"
opts=(-f "$data/wmbutton/wmbutton.conf")
case " $* " in *" -b"*) ;; *)
  [ -e "$HOME/.wmbutton.xpm" ] || opts+=(-b "$data/wmbutton/wmbutton.xpm") ;;
esac
exec -a "$name" "$real" "${opts[@]}" "$@"' ;;
    *) return 0 ;;
  esac
  $SUDO mkdir -p "$DESTDIR$BINDIR"
  $SUDO tee "$DESTDIR$BINDIR/$1" >/dev/null <<EOF
#!/bin/bash
# $1: starts $2 for NEXTSPACE; made by
# Applications/Extra/Dockapps/build.sh (see fix_shim there).
name=$1 real=$2 data=$DATADIR
$body
EOF
  $SUDO chmod 755 "$DESTDIR$BINDIR/$1"
}

STAGE="$BUILD/Dockapps"
mkdir -p "$STAGE"
while IFS='|' read -r name cmd wmclass source desc; do
  name=$(echo $name)
  case "$name" in ''|'#'*) continue ;; esac
  cmd=$(echo $cmd); wmclass=$(echo $wmclass); desc=$(echo $desc)
  prog=${cmd%% *}
  # Debian puts games into /usr/games, which is not in Workspace's PATH (the
  # Dock and the wrappers start dockapps by name: some take their WM_CLASS
  # from argv[0])
  if [ -x "/usr/games/$prog" ] && [ ! -x "/usr/bin/$prog" ]; then
    $SUDO mkdir -p "$DESTDIR$BINDIR"
    $SUDO ln -sf "/usr/games/$prog" "$DESTDIR$BINDIR/$prog"
  fi
  if ! command -v "$prog" >/dev/null && [ ! -e "$DESTDIR$BINDIR/$prog" ] &&
     [ ! -e "$DESTDIR$LIBEXEC/$prog" ]; then
    echo "Skipping $name ($prog not installed)"
    continue
  fi
  # (wmcliphist only shows a fixed-size picture: doubling its window leaves
  # a black border around the picture and makes nothing sharper)
  # (a GTK 3 program of src/ is in $LIBEXEC, see 1.)
  for real in "$LIBEXEC/$prog" "/usr/bin/$prog" "/usr/games/$prog"; do
    file=$real
    [ "$real" = "$LIBEXEC/$prog" ] && file=$DESTDIR$real
    if [ -x "$file" ] && ldd "$file" 2>/dev/null | grep -q 'libgtk-3\.so'; then
      gtk3_shim "$prog" "$real" $([ "$prog" = wmcliphist ] && echo noscale)
      break
    fi
  done
  for real in "/usr/bin/$prog" "/usr/games/$prog"; do
    if [ -x "$real" ]; then
      fix_shim "$prog" "$real"
      break
    fi
  done
  app="$STAGE/$name.app"
  mkdir -p "$app/Resources"
  cat > "$app/$wmclass" <<EOF
#!/bin/sh
# $name.app: starts the $name dockapp.  This file is named after the
# dockapp's WM_CLASS ($wmclass), so that the Dock attaches the running
# dockapp to an icon dragged from /Applications/Dockapps.  Resources/dockapp
# names the program: nextspace-logout stops it at logout.
# The dockapp is started detached and this script exits at once: Workspace
# reports an application that exits with a non-zero code (a dockapp stopped
# at logout ends with SIGTERM) in an alert panel.
log=\$HOME/.local/state/nextspace/dockapps.log
mkdir -p "\${log%/*}"
echo "\$(date '+%F %T') $cmd \$*" >> "\$log"
setsid -f $cmd "\$@" </dev/null >/dev/null 2>> "\$log"
exit 0
EOF
  chmod 755 "$app/$wmclass"
  basename "$prog" > "$app/Resources/dockapp"
  cp "icons/$name.png" "$app/Resources/AppIcon.png"
  # ApplicationDescription: \U escapes keep the plist ASCII
  pdesc=$(printf '%s' "$desc" | python3 -c 'import sys; print("".join(c if ord(c) < 128 else "\\U%04X" % ord(c) for c in sys.stdin.read()))')
  cat > "$app/Resources/Info-gnustep.plist" <<EOF
{
  NSExecutable = "$wmclass";
  ApplicationName = "$name.app";
  ApplicationDescription = "$pdesc";
  ApplicationRelease = "Window Maker dockapp";
  NSIcon = "AppIcon.png";
  NSRole = None;
}
EOF
done < dockapps.list

echo "Installing $(ls "$STAGE" | wc -l) dockapps into $DESTDIR$DEST"
$SUDO rm -rf "$DESTDIR$DEST"
$SUDO mkdir -p "$DESTDIR$DEST"
$SUDO cp -r "$STAGE"/. "$DESTDIR$DEST"/
$SUDO chmod -R a+rX "$DESTDIR$DEST"

#---------------------------------------------------------------- 4. check
# A development install (no DESTDIR) puts the programs into /usr/local/bin,
# but the session's PATH has /Library/bin first: programs left there by the
# nextspace-j-dockapps package (older builds) would be started instead.
if [ -z "$DESTDIR" ]; then
  shadow=""
  for f in "$BINDIR"/*; do
    n=${f##*/}
    if [ -e "/Library/bin/$n" ] && ! cmp -s "$f" "/Library/bin/$n"; then
      shadow="$shadow $n"
    fi
  done
  if [ -n "$shadow" ]; then
    echo >&2
    echo "WARNING: /Library/bin has other versions of:$shadow" >&2
    echo "  The login session's PATH puts /Library/bin before $BINDIR, so the" >&2
    echo "  dockapps would start those (from the nextspace-j-dockapps package)," >&2
    echo "  not the ones just built.  Move them away, for example:" >&2
    echo "    sudo mkdir -p /Library/bin.old && sudo mv$(printf ' /Library/bin/%s' $shadow) /Library/bin.old/" >&2
  fi
fi
