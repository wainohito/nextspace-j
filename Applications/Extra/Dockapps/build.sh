#!/bin/bash
# Window Maker dockapps for NEXTSPACE: /Applications/Dockapps/<name>.app
#
# 1. builds the dockapps in src/ (not in Debian) and installs them into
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
  $SUDO install -D -m 755 -s "$bin" "$DESTDIR$BINDIR/$n"
done

#---------------------------------------------------------------- 2. .app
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
  if ! command -v "$prog" >/dev/null && [ ! -e "$DESTDIR$BINDIR/$prog" ]; then
    echo "Skipping $name ($prog not installed)"
    continue
  fi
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
