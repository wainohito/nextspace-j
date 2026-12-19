#!/bin/sh
# add-to-tree.sh MOZC_SRC: puts nbime-mozc into a Mozc (or Mozlumi) src tree.
set -e
D=$(cd "$(dirname "$0")" && pwd)
cp "$D/nbime_mozc_main.cc" "$1/session/"
grep -q 'name = "nbime_mozc"' "$1/session/BUILD.bazel" || cat "$D/BUILD.fragment" >> "$1/session/BUILD.bazel"
