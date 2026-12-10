#!/bin/bash
# build.sh [kernel-release] — build the patched MacBook8,1 HDA modules
# (snd-hda-intel, snd-hda-codec-generic, snd-hda-codec-cirrus) for a 6.12-era
# kernel (sound/pci/hda layout). All three are built in one Kbuild dir so the
# cirrus module links against the patched generic's symbol CRCs.
set -eu

K="${1:-$(uname -r)}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
V="${K%%-*}"; V="${V%%+*}"            # 6.12.121+deb13-amd64 -> 6.12.121
major="${V%%.*}"; rest="${V#*.}"; minor="${rest%%.*}"
KB="/lib/modules/$K/build"
out="$here/build-$K"
tarball="$here/cache/linux-$V.tar.xz"

[[ -d $KB ]] || { echo "missing $KB: apt install linux-headers-$K" >&2; exit 1; }
if (( major > 6 || (major == 6 && minor >= 17) )); then
    echo "kernel $V uses the sound/hda layout: use upstream install.sh instead" >&2
    exit 1
fi

mkdir -p "$here/cache"
if [[ ! -s $tarball ]]; then
    echo "=== downloading linux-$V.tar.xz ==="
    curl -fL --retry 3 -o "$tarball.part" \
        "https://cdn.kernel.org/pub/linux/kernel/v$major.x/linux-$V.tar.xz"
    mv "$tarball.part" "$tarball"
fi

rm -rf "$out"; mkdir -p "$out"
echo "=== extracting sound/pci/hda ==="
tar -xf "$tarball" -C "$out" --strip-components=4 "linux-$V/sound/pci/hda"

cp "$here/patches/patch_cirrus_mb81.h" "$out/"
python3 -I "$here/patches/apply.py" "$out"

rm -f "$out/Makefile"
cat > "$out/Kbuild" <<'EOF'
CFLAGS_hda_intel.o := -I$(src)
obj-m := snd-hda-intel.o snd-hda-codec-generic.o snd-hda-codec-cirrus.o
snd-hda-intel-y := hda_intel.o
snd-hda-codec-generic-y := hda_generic.o
snd-hda-codec-cirrus-y := patch_cirrus.o
EOF

echo "=== building for $K ==="
make -C "$KB" M="$out" modules
ls -l "$out"/*.ko
echo "BUILD OK: $out"
