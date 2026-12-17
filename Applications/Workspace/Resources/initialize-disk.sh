#!/bin/sh
# Workspace: Disk > Initialize... helper.
#
#   initialize-disk.sh list
#       Print disks that may be initialized, one per line:
#       <device> TAB <size in bytes> TAB <description> TAB <current volume names>
#   initialize-disk.sh format <device> <vfat|exfat|ext4> <name>
#       Erase <device>: new MBR partition table with one partition formatted
#       as <type> named <name>, then mount it.
#
# Only removable / hot-pluggable disks (USB memory, SD cards, external
# drives) are accepted, never a disk holding a mounted system file system.
# Loop devices are accepted only if the user set them up with udisks
# ("udisksctl loop-setup", for tests).  Every check is repeated in "format"
# right before the disk is touched.  All changes go through UDisks2 with
# "auth.no_user_interaction", so polkit never shows a password dialog: a
# disk that UDisks considers a system disk is refused by polkit too.

PATH=/usr/sbin:/usr/bin:/sbin:/bin
# UTF-8 so that lsblk prints non-ASCII labels and mount points as they are
export LC_ALL=C.UTF-8

err()
{
  echo "$*" >&2
  exit 1
}

udisks_prop()  # <device> <property>
{
  udisksctl info -b "$1" 2>/dev/null | sed -n "s/^ *$2: *//p" | head -n 1
}

# Mount points that may be unmounted: where udisks mounts removable media
removable_mount()
{
  case "$1" in
    /media/*|/run/media/*|"") return 0 ;;
  esac
  return 1
}

# Prints reason and returns 1 if <device> must not be initialized
check_device()
{
  dev="$1"

  case "$dev" in
    /dev/*) ;;
    *) echo "$dev is not a device"; return 1 ;;
  esac
  [ -b "$dev" ] || { echo "$dev is not a block device"; return 1; }

  set -- $(lsblk -dnbo TYPE,RM,HOTPLUG,RO,SIZE "$dev" 2>/dev/null)
  type="$1"; rm="$2"; hotplug="$3"; ro="$4"; size="$5"

  case "$type" in
    disk)
      if [ "$rm" != 1 ] && [ "$hotplug" != 1 ]; then
        echo "$dev is not a removable disk"; return 1
      fi
      if [ "$(udisks_prop "$dev" HintSystem)" != false ]; then
        echo "$dev is a system disk"; return 1
      fi
      ;;
    loop)
      if [ "$(udisks_prop "$dev" SetupByUID)" != "$(id -u)" ]; then
        echo "$dev was not set up by you"; return 1
      fi
      ;;
    *)
      echo "$dev is not a whole disk"; return 1
      ;;
  esac
  [ "$ro" = 0 ] || { echo "$dev is read-only"; return 1; }
  [ -n "$size" ] && [ "$size" -gt 0 ] || { echo "$dev has no media"; return 1; }

  # The disk holding the root file system (or any mounted system file system)
  root_src=$(findmnt -no SOURCE / 2>/dev/null)
  for d in $root_src $(lsblk -lnspo NAME "$root_src" 2>/dev/null); do
    [ "$d" = "$dev" ] && { echo "$dev holds the system"; return 1; }
  done

  # Everything on the disk: partitions only, mounted on removable places only
  lsblk -lnpo NAME,TYPE "$dev" | while read -r name ntype; do
    case "$ntype" in
      disk|loop|part) ;;
      *) echo "$name ($ntype) is in use"; exit 1 ;;
    esac
  done || return 1
  lsblk -lnpo NAME "$dev" | while read -r name; do
    findmnt -rno TARGET -S "$name" | while read -r target; do
      removable_mount "$target" || { echo "$name is mounted on $target"; exit 1; }
    done || exit 1
  done || return 1
  grep -q "^$dev" /proc/swaps && { echo "$dev is used for swap"; return 1; }

  return 0
}

describe()
{
  dev="$1"
  vendor=$(lsblk -dno VENDOR "$dev" 2>/dev/null | sed 's/ *$//')
  model=$(lsblk -dno MODEL "$dev" 2>/dev/null | sed 's/ *$//')
  desc=$(echo "$vendor $model" | sed 's/^ *//; s/ *$//')
  if [ -z "$desc" ]; then
    backing=$(cat "/sys/block/${dev#/dev/}/loop/backing_file" 2>/dev/null)
    if [ -n "$backing" ]; then
      desc="Disk image $(basename "$backing")"
    else
      desc="Disk"
    fi
  fi
  # lsblk -l escapes non-ASCII labels (\xe5...): ask each partition alone
  labels=$(lsblk -lnpo NAME "$dev" | while read -r part; do
             [ "$part" = "$dev" ] && continue
             lsblk -dno LABEL "$part"
           done | awk 'NF {printf "%s%s", sep, $0; sep=", "}')
  printf '%s\t%s\t%s\t%s\n' "$dev" "$(lsblk -dnbo SIZE "$dev")" "$desc" "$labels"
}

do_list()
{
  for dev in $(lsblk -dnpo NAME); do
    check_device "$dev" >/dev/null && describe "$dev"
  done
  return 0
}

udisks_call()  # <object> <method> <args...>
{
  obj="$1"; method="$2"; shift 2
  gdbus call --system --timeout 3600 --dest org.freedesktop.UDisks2 \
    --object-path "$obj" --method "org.freedesktop.UDisks2.$method" "$@"
}

# Mount again what was unmounted, when nothing has been erased yet
remount()
{
  for name_dev in $unmounted; do
    udisksctl mount -b "$name_dev" --no-user-interaction >/dev/null 2>&1
  done
}

do_format()
{
  dev="$1"; fstype="$2"; name="$3"

  reason=$(check_device "$dev") || err "$reason"
  case "$name" in
    *"'"*|*\\*) err "The name must not contain ' or \\" ;;
  esac
  case "$fstype" in
    vfat)  ptype=0x0c ;;
    exfat) ptype=0x07 ;;
    ext4)  ptype=0x83 ;;
    *) err "Unknown format $fstype" ;;
  esac
  object="/org/freedesktop/UDisks2/block_devices/${dev#/dev/}"

  # Unmount everything on the disk (removable mounts only - checked above)
  unmounted=""
  for name_dev in $(lsblk -lnpo NAME "$dev"); do
    if [ -n "$(findmnt -rno TARGET -S "$name_dev")" ]; then
      udisksctl unmount -b "$name_dev" --no-user-interaction >/dev/null || \
        { remount; err "Couldn't unmount $name_dev"; }
      unmounted="$unmounted $name_dev"
    fi
  done

  # Last check right before erasing
  reason=$(check_device "$dev") || { remount; err "$reason"; }

  udisks_call "$object" Block.Format "'dos'" \
    "{'auth.no_user_interaction': <true>}" >/dev/null || \
    { remount; err "Couldn't create the partition table on $dev"; }

  fsopts="'auth.no_user_interaction': <true>"
  [ -n "$name" ] && fsopts="$fsopts, 'label': <'$name'>"
  [ "$fstype" = ext4 ] && fsopts="$fsopts, 'take-ownership': <true>"
  result=$(udisks_call "$object" PartitionTable.CreatePartitionAndFormat \
             0 0 "'$ptype'" "''" "{'auth.no_user_interaction': <true>}" \
             "'$fstype'" "{$fsopts}") || err "Couldn't format $dev as $fstype"
  part=$(echo "$result" | sed -n "s|.*'/org/freedesktop/UDisks2/block_devices/\([^']*\)'.*|/dev/\1|p")
  [ -b "$part" ] || err "Couldn't find the new partition on $dev"

  # udisksctl prints non-ASCII paths as "?" without a UTF-8 locale and
  # findmnt escapes them: take the mount point from lsblk.
  udisksctl mount -b "$part" --no-user-interaction >/dev/null 2>&1
  mounted=$(lsblk -no MOUNTPOINT "$part" | head -n 1)
  echo "$part	$mounted"
  return 0
}

case "$1" in
  list)   do_list ;;
  check)  check_device "$2" ;;
  format) [ $# -eq 4 ] || err "usage: $0 format <device> <vfat|exfat|ext4> <name>"
          do_format "$2" "$3" "$4" ;;
  *)      err "usage: $0 list | check <device> | format <device> <type> <name>" ;;
esac
