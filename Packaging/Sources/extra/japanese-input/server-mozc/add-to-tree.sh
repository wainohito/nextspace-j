#!/bin/sh
# add-to-tree.sh MOZC_SRC: puts nbime-mozc into a Mozc (or Mozlumi) src tree.
# A tree that has it from before gets the current source and rule (the
# rule's dependencies change with the server).
set -e
D=$(cd "$(dirname "$0")" && pwd)
B="$1/session/BUILD.bazel"
cp "$D/nbime_mozc_main.cc" "$1/session/"
if grep -q 'name = "nbime_mozc"' "$B"; then
  # the rule added before: from its comment to the closing ")"
  awk '/^# NEXTSPACE-J: the NBInputMethod engine server/ { skip = 1 }
       skip && /^\)$/ { skip = 0; next }
       !skip' "$B" > "$B.new" && mv "$B.new" "$B"
fi
cat "$D/BUILD.fragment" >> "$B"
