#!/bin/bash
# Create an empty disk image file with a file system on it.
export PATH="/usr/sbin:/sbin:$PATH"

read -r -p "Image file to create (full path): " FILE
FILE="${FILE/#\~/$HOME}"
if [ -z "$FILE" ];then
  echo "no file given"
  exit 1
fi
if [ -e "$FILE" ];then
  echo "$FILE already exists"
  exit 1
fi

read -r -p "Size in MB [10]: " SIZE
SIZE="${SIZE:-10}"
case "$SIZE" in
  ''|*[!0-9]*) echo "the size must be a number of MB"; exit 1 ;;
esac

read -r -p "File system (vfat, exfat, ext4) [vfat]: " TYPE
TYPE="${TYPE:-vfat}"
if ! command -v "mkfs.$TYPE" >/dev/null 2>&1 ;then
  echo "mkfs.$TYPE not found"
  exit 1
fi

echo ""
echo "creating new file at $FILE ($SIZE MB)"
dd if=/dev/zero of="$FILE" bs=1M count="$SIZE" status=none || exit 1

echo ""
echo "making $TYPE file system"
if ! "mkfs.$TYPE" "$FILE" ;then
  rm -f "$FILE"
  exit 1
fi

echo ""
echo "DONE: $FILE"
