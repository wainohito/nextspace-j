#!/bin/bash
# The VAIO type P kernel (Atom Z5xx "Poulsbo", GMA500), as Debian packages
# for the NEXTSPACE-J apt repository (i386, Debian 12):
#
#   kernel/build.sh [OUT_DIR]              the packages, from vaiop.config
#   kernel/build.sh config BASE_CONFIG     vaiop.config again, from a Debian
#                                          686 kernel's config (/boot/config-*)
#
# Packages (version $V-$REV~deb12, kernel release $V$LV):
#   linux-image-$V$LV, linux-headers-$V$LV       (make bindeb-pkg)
#   linux-image-vaiop, linux-headers-vaiop       always the latest of them
#
# The GMA500 driver is Poulsback's (https://github.com/ishad0w/poulsback,
# MIT/GPL-2.0): its gma500.patch and module sources, from the release's
# kernel corresponding-source archive (pinned by SHA-256 below), make
# drivers/gpu/drm/gma500 build poulsback.ko instead of gma500_gfx.ko. The
# image Provides poulsback-kernel-uapi, so Poulsback's Mesa, VA-API and X
# drivers (repo.poulsback.in) install beside it.
# (bindeb-pkg's linux-libc-dev is left out: Debian's is the one to use)
#
# Builds on any x86 Debian (amd64 too: ARCH=i386); needs build-essential,
# bc, bison, flex, libssl-dev, libelf-dev, rsync, lz4, cpio, curl.
set -euo pipefail

V=6.1.195        # the kernel.org version
REV=5            # our package revision: one more for each new build of $V
MREV=+1          # the metapackages' own change on top ($V-$REV$MREV~deb12;
                 # "" again with a new REV): "build.sh meta OUT_DIR" makes them alone
LV=-vaiop-pb     # local version: a new name keeps the older kernel installed
# Poulsback: the release, its kernel corresponding-source archive and the
# kernel uapi version its user-space packages ask for (packaging/packages.json)
PB_TAG=v0.1.0+beta
PB_ID=20261222-4010990-01832
PB_SHA=f0162ff5dbfb753d0f606d9bb85f6a4e8076730b94e71de8b6d3da22ff8e5b2e
PB_UAPI=1
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${KERNEL_WORK:-$HOME/vaiop-kernel-work}
SRC=$WORK/linux-$V
OBJ=$WORK/build-$V
MK=(make -C "$SRC" O="$OBJ" ARCH=i386 -j"$(nproc)")
C=("$SRC/scripts/config" --file "$OBJ/.config")

source_tree() {
  local tarball=$WORK/linux-$V.tar.xz
  mkdir -p "$WORK" "$OBJ"
  if [ ! -d "$SRC" ] && [ ! -s "$tarball" ]; then
    curl -fL --retry 3 -o "$tarball.part" "https://cdn.kernel.org/pub/linux/kernel/v${V%%.*}.x/linux-$V.tar.xz"
    mv "$tarball.part" "$tarball"
  fi
  [ -d "$SRC" ] || tar -xf "$tarball" -C "$WORK"
  local p
  for p in "$HERE"/patches/*.patch; do
    patch -d "$SRC" -p1 -R --dry-run -s -f < "$p" >/dev/null 2>&1 || patch -d "$SRC" -p1 -s < "$p"
  done
  poulsback_tree
}

# drivers/gpu/drm/gma500 as Poulsback builds it (tools/build-kernel.py
# prepare_sources: gma500.patch, the module sources beside it, the Makefile
# lines), once per source tree
poulsback_tree() {
  local tar=$WORK/poulsback-$PB_ID-kernel-source.tar drv=$WORK/poulsback-$PB_ID
  local gma=$SRC/drivers/gpu/drm/gma500 series f
  [ -e "$gma/poulsback.stamp" ] && return
  if [ ! -s "$tar" ]; then
    curl -fL --retry 3 -o "$tar.part" \
      "https://github.com/ishad0w/poulsback/releases/download/${PB_TAG//+/%2B}/poulsback-$PB_ID-all-targets-linux-6.1-kernel-corresponding-source.tar"
    mv "$tar.part" "$tar"
  fi
  echo "$PB_SHA  $tar" | sha256sum -c --quiet
  rm -rf "$drv"; mkdir -p "$drv"
  tar -xOf "$tar" driver.tar | tar -xf - -C "$drv"
  series=$(ls -d "$drv"/kernel/linux/6.1.* | head -1)
  patch -d "$gma" -p1 -s --no-backup-if-mismatch < "$series/gma500.patch"
  # the module sources: kernel/ (not linux/, not tests), the uapi headers,
  # the release header and the shared src/ files
  ( cd "$drv"
    find kernel -path kernel/linux -prune -o -type f \( -name '*.c' -o -name '*.h' -o -name '*.inc' \) \
         ! -path '*/test/*' ! -name '*_test.*' -print
    printf '%s\n' include/uapi/poulsback/poulsback_{bo,exec,video}_uapi.h include/poulsback_release.h \
      src/raster/sgx535_zls.h src/video/msvdx_cmd.h
    for f in raster/sgx535_engine121 raster/sgx535_2d_encoder compiler/sgx535_use_code_bank \
             raster/sgx535_spm video/msvdx_firmware video/msvdx_proto video/msvdx_s3 video/msvdx_validate; do
      printf 'src/%s.c\nsrc/%s.h\n' "$f" "$f"
    done ) | while read -r f; do
    [ ! -e "$gma/${f##*/}" ] || { echo "poulsback: ${f##*/} twice" >&2; exit 1; }
    cp "$drv/$f" "$gma/"
  done
  objs=$(sed -n '/^MODULE_OBJECTS = (/,/^)/p' "$drv/tools/build-kernel.py" | grep -o '"[^"]*"' | tr -d '"' | tr -s ' \n' ' ')
  [ -n "$objs" ] || { echo "poulsback: no MODULE_OBJECTS" >&2; exit 1; }
  { echo
    echo "poulsback-y += $objs"
    echo 'ccflags-y += -I$(src) -DPOULSBACK_SELFCHECK=0'
    echo "ccflags-y += -ffile-prefix-map=\$(src)=/poulsback-kernel -ffile-prefix-map=\$(abspath \$(src))=/poulsback-kernel"
    for f in $objs; do echo "CFLAGS_$f += -Werror=unused-value"; done
  } >> "$gma/Makefile"
  touch "$gma/poulsback.stamp"
}

# vaiop.config: what the VAIO type P has, built in when the start needs it
# (no initramfs), the rest of the family's hardware and common USB devices
# as modules, and nothing that slows the start.
make_config() {
  local base=$1 lsmod=$OBJ/lsmod.txt s
  cp "$base" "$OBJ/.config"
  # the modules to keep: the VPCP11's lsmod, and what the other models of the
  # family (VGN-P: Atheros Wi-Fi, Gobi WWAN) and the usual USB devices need
  cp "$HERE/lsmod.vaiop" "$lsmod"
  for s in usb_storage uas vfat fat msdos nls_cp437 nls_cp932 nls_iso8859_1 nls_utf8 \
           isofs udf exfat ntfs3 squashfs overlay snd_usb_audio cdc_acm \
           ax88179_178a asix r8169 tun wireguard nft_chain_nat nft_masq nf_nat \
           nft_reject_inet nft_reject nf_reject_ipv4 nf_reject_ipv6 nft_limit \
           nft_fib_inet nft_fib nft_fib_ipv4 nft_fib_ipv6 nft_queue nft_log uinput \
           cpufreq_conservative cpufreq_powersave cpufreq_userspace \
           ath9k ath9k_htc qcserial qmi_wwan option cdc_wdm ftdi_sio pl2303 cp210x ch341 \
           usblp sr_mod mmc_block sdhci_pci rtsx_usb_sdmmc rtsx_usb rt2800usb rtl8xxxu \
           rtl8192cu mt7601u hid_apple hid_logitech_dj hid_microsoft mspro_block ms_block; do
    echo "$s 0 0" >> "$lsmod"
  done
  "${MK[@]}" LSMOD="$lsmod" localyesconfig </dev/null >/dev/null
  # modules again: what needs firmware, is not always used, or is not this
  # machine's
  for s in IWLWIFI IWLDVM IWLMVM MAC80211 CFG80211 \
           BT BT_HCIBTUSB BT_RTL BT_BCM BT_INTEL BT_MTK BT_RFCOMM BT_BNEP \
           USB_RTL8152 USB_USBNET USB_NET_CDCETHER USB_NET_CDC_NCM \
           MEDIA_SUPPORT VIDEO_DEV USB_VIDEO_CLASS \
           SND_HDA_INTEL SND_HDA_CODEC_REALTEK SND_HDA_GENERIC \
           USB_STORAGE USB_UAS FUSE_FS BINFMT_MISC SONY_LAPTOP \
           ISO9660_FS UDF_FS EXFAT_FS NTFS3_FS VFAT_FS MSDOS_FS SND_USB_AUDIO \
           HID_MULTITOUCH INPUT_JOYDEV TUN WIREGUARD \
           DRM_GMA500 USB_EHCI_HCD USB_EHCI_PCI USB_UHCI_HCD USB_HID \
           ATH9K ATH9K_HTC ATH9K_HW ATH9K_COMMON ATH_COMMON \
           USB_SERIAL USB_SERIAL_WWAN USB_SERIAL_QUALCOMM USB_NET_QMI_WWAN USB_SERIAL_OPTION USB_WDM \
           USB_SERIAL_FTDI_SIO USB_SERIAL_PL2303 USB_SERIAL_CP210X USB_SERIAL_CH341 USB_PRINTER \
           BLK_DEV_SR CDROM MMC MMC_BLOCK MMC_SDHCI MMC_SDHCI_PCI MMC_REALTEK_USB MISC_RTSX_USB \
           RT2800USB RT2X00 RTL8XXXU RTL8192CU MT7601U HID_APPLE HID_LOGITECH HID_LOGITECH_DJ \
           HID_MICROSOFT MEMSTICK MSPRO_BLOCK MS_BLOCK DRM_SCHED; do
    "${C[@]}" --module "$s" 2>/dev/null || true
  done
  # built in: what the start needs
  for s in ATA ATA_SFF ATA_BMDMA PATA_SCH ATA_GENERIC SCSI BLK_DEV_SD EXT4_FS \
           DRM DRM_KMS_HELPER FB FRAMEBUFFER_CONSOLE \
           USB HID HID_GENERIC INPUT_EVDEV MOUSE_PS2 SERIO_RAW ACPI_VIDEO \
           ZRAM ZSMALLOC LZ4_COMPRESS CRYPTO_LZ4 AUTOFS_FS \
           SQUASHFS SQUASHFS_ZSTD SQUASHFS_XZ OVERLAY_FS BLK_DEV_LOOP \
           NF_TABLES NF_TABLES_INET NFT_CT NF_CONNTRACK; do
    "${C[@]}" --enable "$s"
  done
  # the console takes the screen only when it has something to say: the
  # boot screen GRUB left stays (nextspace-j-bootsplash)
  "${C[@]}" --enable FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER
  # nothing that slows the start or that this machine cannot use
  for s in IMA EVM MODULE_SIG MODULE_SIG_ALL DEBUG_INFO DEBUG_INFO_DWARF5 \
           DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT DEBUG_INFO_BTF X86_X32 \
           HIBERNATION ISAPNP PNPBIOS SECURITY_LOCKDOWN_LSM SECURITY_LOCKDOWN_LSM_EARLY \
           INTEGRITY CRYPTO_FIPS RAID6_PQ_BENCHMARK DRM_I915 DRM_NOUVEAU DRM_RADEON DRM_AMDGPU; do
    "${C[@]}" --disable "$s" 2>/dev/null || true
  done
  "${C[@]}" --enable DEBUG_INFO_NONE --enable CRYPTO_MANAGER_DISABLE_TESTS
  "${C[@]}" --set-str SYSTEM_TRUSTED_KEYS "" --set-str SYSTEM_REVOCATION_KEYS ""
  "${C[@]}" --set-str LOCALVERSION "$LV" --disable LOCALVERSION_AUTO --set-str CMDLINE ""
  "${C[@]}" --disable KERNEL_XZ --enable KERNEL_LZ4   # the fastest to unpack
  "${MK[@]}" olddefconfig >/dev/null
  # the result, without the lines that differ between build systems
  grep -v '^CONFIG_\(CC_VERSION_TEXT\|GCC_VERSION\|AS_VERSION\|LD_VERSION\|CLANG_VERSION\|LLD_VERSION\|PAHOLE_VERSION\|RUSTC_VERSION\)=' \
    "$OBJ/.config" > "$HERE/vaiop.config"
  echo "$HERE/vaiop.config"
}

meta_package() {  # NAME DEPENDS DESCRIPTION
  local d=$WORK/meta/$1
  rm -rf "$d"; mkdir -p "$d/DEBIAN"
  cat > "$d/DEBIAN/control" <<EOT
Package: $1
Version: $V-$REV$MREV~deb12
Architecture: i386
Maintainer: NEXTSPACE-J <https://github.com/wainohito/nextspace-j>
Depends: $2
Section: kernel
Priority: optional
Homepage: https://github.com/wainohito/nextspace-j
Description: $3
 Depends on the latest kernel built for the Sony VAIO type P (VPCP11,
 VGN-P: Atom Z5xx, GMA500) by NEXTSPACE-J, so that apt upgrade brings
 the new ones.
EOT
  dpkg-deb --root-owner-group -Zxz --build "$d" "$OUT/${1}_$V-$REV$MREV~deb12_i386.deb" >/dev/null
}

# linux-image-vaiop brings the GPU drivers too: the kernel's driver is
# Poulsback's, and an upgrade from the gma500_gfx kernel must not leave
# out its user space (vaiop-poulsback is a new package: apt upgrade alone
# would not install it)
meta_packages() {
  meta_package linux-image-vaiop "linux-image-$V$LV (= $V-$REV~deb12), vaiop-poulsback" \
    "Linux kernel for the Sony VAIO type P (latest)"
  meta_package linux-headers-vaiop "linux-headers-$V$LV (= $V-$REV~deb12), linux-image-vaiop (= $V-$REV$MREV~deb12)" \
    "Linux kernel headers for the Sony VAIO type P (latest)"
}

provides() {  # DEB "PROVIDES": add a Provides line to a built package
  local t; t=$(mktemp -d "$WORK/provides.XXXXXX")
  dpkg-deb -R "$1" "$t"
  sed -i "/^Provides:/d; /^Description:/i Provides: $2" "$t/DEBIAN/control"
  dpkg-deb --root-owner-group -Zxz --build "$t" "$1" >/dev/null
  rm -rf "$t"
}

if [ "${1:-}" = config ]; then
  [ -r "${2:-}" ] || { echo "usage: $0 config /boot/config-6.1.0-NN-686" >&2; exit 1; }
  source_tree
  make_config "$2"
  exit 0
fi

if [ "${1:-}" = meta ]; then
  OUT=$(mkdir -p "${2:-$HERE/out}" && cd "${2:-$HERE/out}" && pwd)
  WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
  meta_packages
  ls -la "$OUT"/linux-*-vaiop_*
  exit 0
fi

OUT=$(mkdir -p "${1:-$HERE/out}" && cd "${1:-$HERE/out}" && pwd)
source_tree
cp "$HERE/vaiop.config" "$OBJ/.config"
"${C[@]}" --set-str LOCALVERSION "$LV"
"${MK[@]}" olddefconfig >/dev/null
grep -qx 'CONFIG_DRM_GMA500=m' "$OBJ/.config"
"${MK[@]}" KDEB_PKGVERSION="$V-$REV~deb12" bindeb-pkg >/dev/null
dpkg-deb -c "$WORK/linux-image-$V${LV}_$V-$REV~deb12_i386.deb" | grep '/gma500/poulsback\.ko$' >/dev/null
# Poulsback's user space checks the kernel's driver interface by this
provides "$WORK/linux-image-$V${LV}_$V-$REV~deb12_i386.deb" "poulsback-kernel-uapi (= $PB_UAPI)"
for p in linux-image linux-headers; do
  mv "$WORK/$p-$V${LV}_$V-$REV~deb12_i386.deb" "$OUT/"
done
rm -f "$WORK"/linux-libc-dev_*.deb "$WORK"/linux-upstream_*
meta_packages
ls -la "$OUT"
