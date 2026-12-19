#!/bin/bash
#
# Build the engine servers of NBInputMethod (PROTOCOL.md):
#   nbime-mozc     google/mozc 3.33.6133, its own dictionary
#   nbime-mozlumi  Mozlumi 1.3.7 (romaji typo fixes), its "daily" dictionary
# from pinned sources, with server-mozc/ built into each tree.
#
#   build-engines.sh DEST [WORK]
#
# DEST/bin gets the two programs, DEST/doc the notices of what they contain.
# WORK (default /var/tmp/nbime-engines) keeps the checkouts and is reused:
# Bazel's cache (~/.cache/bazel) makes a second build quick.
#
# Needs the network (sources, Bazel and its dependencies, the dictionary
# inputs of Mozlumi) and sudo for the build packages.  Mozlumi prepares its
# dictionary with its own PowerShell scripts (as its CI does): PowerShell is
# installed from Microsoft's release when missing.
#
# The nico/pixiv words of Mozlumi's daily dictionary (dic-nico-intersection-
# pixiv: scraped from Nicopedia and pixiv Encyclopedia, no license) are left
# out; NBIME_NICO_PIXIV=1 keeps them (for a build of one's own).
set -e

DEST=$(mkdir -p "$1" && cd "$1" && pwd) || { echo "usage: $0 DEST [WORK]" >&2; exit 2; }
WORK=$(mkdir -p "${2:-/var/tmp/nbime-engines}" && cd "${2:-/var/tmp/nbime-engines}" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)

MOZC_URL=https://github.com/google/mozc.git
MOZC_TAG=3.33.6133
MOZC_COMMIT=c9163b6bb1010671781b8acd358b025c519fc1e0
MOZLUMI_URL=https://github.com/Curren-Lumi-Project/mozlumi.git
MOZLUMI_TAG=v1.3.7-build109
MOZLUMI_COMMIT=cf979049c06dddd787d26a6cf55b6d954c1fad96
BAZELISK_URL=https://github.com/bazelbuild/bazelisk/releases/download/v1.31.0/bazelisk-linux-amd64
BAZELISK_SHA256=37c6c243a5a0d2cb6a16a74012c108c47ae9eb5c0455251881e66e7f393a4ce1
PWSH_URL=https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/powershell_7.7.1-1.deb_amd64.deb
PWSH_SHA256=1ffa95b01af211cfaa694874125ed8944bae4003d08dc62aa000da9913b745da
BUILD_PACKAGES="git curl ca-certificates build-essential clang pkg-config libglib2.0-dev python3 python-is-python3 bzip2"

info() { printf '\n\033[1;36m---- %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }

[ "$(dpkg --print-architecture)" = amd64 ] || die "build-engines.sh: amd64 only (pinned Bazelisk and PowerShell)"

# fetch URL SHA256 FILE
fetch() {
  [ -f "$3" ] && echo "$2  $3" | sha256sum -c --status && return 0
  curl -sSLf -o "$3.part" "$1" || die "download failed: $1"
  echo "$2  $3.part" | sha256sum -c --status || die "checksum mismatch: $1"
  mv "$3.part" "$3"
}

# checkout URL TAG COMMIT DIR [--recurse-submodules]
checkout() {
  if [ ! -d "$4/.git" ]; then
    git clone -q --depth 1 --branch "$2" $5 ${5:+--shallow-submodules} "$1" "$4" || die "clone failed: $1"
  fi
  [ "$(git -C "$4" rev-parse HEAD)" = "$3" ] || die "$4: not at $2 ($3)"
}

info "Build packages"
missing=$(for p in $BUILD_PACKAGES; do dpkg -s "$p" >/dev/null 2>&1 || echo "$p"; done)
[ -z "$missing" ] || sudo apt-get install -y -q $missing >/dev/null || die "apt-get install $missing"
mkdir -p "$WORK/bin"
fetch "$BAZELISK_URL" "$BAZELISK_SHA256" "$WORK/bin/bazelisk"
chmod 755 "$WORK/bin/bazelisk"
if ! command -v pwsh >/dev/null; then
  fetch "$PWSH_URL" "$PWSH_SHA256" "$WORK/powershell.deb"
  sudo apt-get install -y -q "$WORK/powershell.deb" >/dev/null || die "PowerShell"
fi

# build TREE NAME: //session:nbime_mozc in TREE/src -> DEST/bin/nbime-NAME
build() {
  info "nbime-$2 ($1)"
  sh "$HERE/server-mozc/add-to-tree.sh" "$1/src"
  (cd "$1/src" && "$WORK/bin/bazelisk" build --config oss_linux --config release_build \
     //session:nbime_mozc) || die "nbime-$2: build failed"
  install -D -m 755 "$1/src/bazel-bin/session/nbime_mozc" "$DEST/bin/nbime-$2"
  strip "$DEST/bin/nbime-$2"
}

#---------------------------------------------------------------- Mozc
info "google/mozc $MOZC_TAG"
checkout "$MOZC_URL" "$MOZC_TAG" "$MOZC_COMMIT" "$WORK/mozc" --recurse-submodules
build "$WORK/mozc" mozc

#---------------------------------------------------------------- Mozlumi
info "Mozlumi $MOZLUMI_TAG"
checkout "$MOZLUMI_URL" "$MOZLUMI_TAG" "$MOZLUMI_COMMIT" "$WORK/mozlumi"
G="$WORK/mozlumi/src/data/dictionary_koyasi/generated"
if [ ! -s "$G/profiled/mozcdic-ut-daily.txt" ]; then
  info "Mozlumi: the daily dictionary (its prepare_daily_dictionary.ps1)"
  (cd "$WORK/mozlumi" &&
     pwsh -NoProfile -File tools/dictionary/prepare_daily_dictionary.ps1 -BashPath /bin/bash) ||
    die "Mozlumi: the daily dictionary failed"
fi
NICO="$G/profiled/dic-nico-pixiv-delta.txt"
if [ "${NBIME_NICO_PIXIV:-0}" != 1 ]; then
  info "Mozlumi: without the nico/pixiv words"
  [ -s "$NICO" ] && mv "$NICO" "$NICO.left-out"
  : > "$NICO"
elif [ -e "$NICO.left-out" ]; then
  mv -f "$NICO.left-out" "$NICO"
fi
build "$WORK/mozlumi" mozlumi

#---------------------------------------------------------------- notices
info "Notices"
D="$DEST/doc"
rm -rf "$D"; mkdir -p "$D"
cp "$WORK/mozc/LICENSE" "$D/LICENSE.mozc"
cp "$WORK/mozc/src/data/dictionary_oss/README.txt" "$D/README.mozc-dictionary"
cp "$WORK/mozlumi/LICENSE" "$D/LICENSE.mozlumi"
cp "$WORK/mozlumi/THIRD_PARTY_NOTICES.md" "$D/THIRD_PARTY_NOTICES.mozlumi.md"
NICO_JSON="$G/nico_pixiv/*.json"
[ "${NBIME_NICO_PIXIV:-0}" = 1 ] || NICO_JSON=""
for f in "$G"/merge-ut-source.json $NICO_JSON "$G"/personal_names/*.json; do
  [ -f "$f" ] && cp "$f" "$D/mozlumi-dictionary-$(basename "$f")"
done
cp "$HERE/DICTIONARIES" "$D/DICTIONARIES"
[ "${NBIME_NICO_PIXIV:-0}" = 1 ] &&
  echo "This build keeps the nico/pixiv words (dic-nico-intersection-pixiv, NBIME_NICO_PIXIV=1)." >> "$D/DICTIONARIES"
for p in mozc mozlumi; do
  echo "nbime-$p: $(sha256sum "$DEST/bin/nbime-$p" | cut -d' ' -f1)"
done
echo "Done: $DEST"
