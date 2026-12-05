#!/bin/bash
#
# Move a NEXTSPACE-J installed with install.sh to the packages of the
# NEXTSPACE-J apt repository, so that it is updated with apt (Workspace >
# Info > System Update) like an installation from the ISO.
#
#   Packaging/deb/migrate-to-apt.sh
#
# Run as the normal user who uses NEXTSPACE-J (sudo is used when needed);
# other users of the computer: run it again as them with --user-only.
#
#   1. adds the apt repository (its key and nextspace-j.sources);
#   2. installs nextspace-j-desktop: the packages take over the files
#      install.sh put in /usr/NextSpace, /Library, /Applications...;
#   3. removes what only install.sh used: /usr/local/bin/nextspace-fonts and
#      the dockapps there (the packages have them in /usr/NextSpace/bin and
#      /Library/bin), /var/lib/nextspace-j (install.sh --update's record);
#   4. for this user: the session goes back to the system's default
#      (Login.app's Login.user, scripts in /usr/NextSpace/bin) instead of
#      ~/.local/bin; settings (fonts, Dock...) are kept.
# Then log out and log in again.
set -e

URL=https://wainohito.github.io/nextspace-j-apt/
KEYRING=/usr/share/keyrings/nextspace-j-archive-keyring.gpg
HERE=$(cd "$(dirname "$0")" && pwd)

info() { printf '\n\033[1;33m==== %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" != 0 ] || die "Run this script as a normal user, not as root (it uses sudo)."
. /etc/os-release
case "${VERSION_ID%%.*}-$(dpkg --print-architecture)" in
  12-i386 | 13-amd64 | 13-arm64) ;;
  *) die "NEXTSPACE-J packages are made for Debian 12 i386 and Debian 13 amd64/arm64 (found $PRETTY_NAME, $(dpkg --print-architecture))." ;;
esac

user_only=""
[ "$1" = --user-only ] && user_only=1

if [ -z "$user_only" ]; then
  [ -d /usr/NextSpace ] || die "NEXTSPACE-J is not installed here: install it from the ISO or with apt instead (README)."

  info "1. The NEXTSPACE-J apt repository"
  sudo install -D -m 644 "$HERE/nextspace-j-archive-keyring.gpg" "$KEYRING"
  printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: main\nSigned-By: %s\n' \
    "$URL" "$VERSION_CODENAME" "$KEYRING" | sudo tee /etc/apt/sources.list.d/nextspace-j.sources >/dev/null
  sudo apt-get update -q
  LC_ALL=C apt-cache policy nextspace-j-desktop | grep -q 'Candidate: [0-9]' ||
    die "The repository has no nextspace-j-desktop for $(dpkg --print-architecture) yet: keep using install.sh --update."

  info "2. NEXTSPACE-J packages (they take over install.sh's files)"
  # install.sh made the same configuration files: take the packages' ones
  sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q \
       -o Dpkg::Options::=--force-confnew nextspace-j-desktop

  info "3. Files only install.sh used"
  for f in nextspace-fonts cputnik wmamixer wmbluecpu wmnetload wmwifi wmpuzzle; do
    [ -e "/usr/local/bin/$f" ] || [ -L "/usr/local/bin/$f" ] || continue
    sudo rm -f "/usr/local/bin/$f" && echo "removed /usr/local/bin/$f"
  done
  sudo rm -rf /var/lib/nextspace-j
  # Files install.sh left that no package has (older builds): only listed
  # (dpkg's file lists read once: dpkg -S per file takes minutes)
  owned=$(mktemp)
  cat /var/lib/dpkg/info/*.list | sort -u > "$owned"
  left=$(for d in /usr/NextSpace /Library /Applications /Developer; do
           [ -d "$d" ] && find "$d" -type f -print
         done | sort | comm -23 - "$owned" | wc -l)
  rm -f "$owned"
  echo "Files under /usr/NextSpace /Library /Applications /Developer that no package has: $left"
  echo "(left as they are; they are from install.sh's builds)"
fi

info "4. The session of $USER: the system's default instead of ~/.local/bin"
state="$HOME/.local/state/nextspace"
mkdir -p "$state"
# The settings exist already: the first login setup must not run again
# (WhiteGate.app is put into the Dock at the next login: whitegate-docked
# isn't there yet)
touch "$state/user-setup-done"
login="$HOME/Library/Preferences/.NextSpace/Login"
if [ -f "$login" ] && grep -q '\.local/bin/nextspace-autostart' "$login"; then
  mv "$login" "$login.install-sh"
  cp /usr/NextSpace/Apps/Login.app/Resources/Login.user "$login"
  echo "Login session: Login.app's default (old one: $login.install-sh)"
fi
for f in nextspace-autostart nextspace-logout nextspace-wm-setup nextspace-user-setup; do
  [ -e "$HOME/.local/bin/$f" ] && rm -f "$HOME/.local/bin/$f" && echo "removed ~/.local/bin/$f"
done

info "Done"
echo "Log out and log in again to use the packaged NEXTSPACE-J."
echo "Updates from now on: Workspace > Info > System Update (or sudo apt upgrade)."
