#!/bin/bash
# apple-bt-serdev with DKMS: built for the running kernel and every kernel
# with headers, and again by DKMS for the kernels installed later.
#
# install.sh       install (and load the module now)
# install.sh -r    remove
#
# The nextspace-j-apple-bt-dkms package does the same; this is for a
# checkout (Hardware/MacBook8.1/install.sh runs it).
set -eu
[[ $EUID -eq 0 ]] || { echo "must be root: sudo $0 $*"; exit 1; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
name=apple-bt-serdev
ver=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' "$here/dkms.conf")

if dpkg-query -W -f '${Status}' nextspace-j-apple-bt-dkms 2>/dev/null | grep -q 'ok installed'; then
    echo "$name: installed by the nextspace-j-apple-bt-dkms package"
    [[ ${1:-} == -r ]] && echo "remove it with: apt remove nextspace-j-apple-bt-dkms"
    exit 0
fi

if [[ ${1:-} == -r ]]; then
    modprobe -r "$name" 2>/dev/null || true
    dkms remove -m "$name" -v "$ver" --all 2>/dev/null || true
    rm -rf "/usr/src/$name-$ver" "/etc/modprobe.d/$name.conf"
    echo "$name removed (Bluetooth comes back as it was after a reboot)"
    exit 0
fi

command -v dkms >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y dkms
dkms remove -m "$name" -v "$ver" --all 2>/dev/null || true
rm -rf "/usr/src/$name-$ver"
install -d "/usr/src/$name-$ver"
install -m 0644 "$here/$name.c" "$here/Makefile" "$here/dkms.conf" "/usr/src/$name-$ver/"
install -m 0644 "$here/$name.conf" /etc/modprobe.d/
dkms add -m "$name" -v "$ver"
for k in /lib/modules/*; do
    k=$(basename "$k")
    [[ -e /lib/modules/$k/build ]] || continue
    dkms install -m "$name" -v "$ver" -k "$k" || echo "$name: build for $k failed" >&2
done
modprobe "$name" 2>/dev/null || true
echo "$name $ver installed"
