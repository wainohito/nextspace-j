#!/bin/bash
# MacBook8,1 (12-inch, Early 2015) support for NextSpace-J on Debian 13:
#   WiFi (BCM4350 firmware + polkitd for NetworkManager), built-in speaker
#   (patched HDA drivers), speaker EQ, headphone auto-switch, suspend/resume,
#   Bluetooth (../apple-bt-serdev with DKMS, BlueZ).
#
# install.sh [kernel-release]      install everything (builds if needed)
# install.sh --modules-only <K>    modules only (used by the kernel hook)
# install.sh -r                    remove everything
set -eu
[[ $EUID -eq 0 ]] || { echo "must be root: sudo $0 $*"; exit 1; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
action=install
case "${1:-}" in
    -r|--remove) action=remove; shift;;
    --modules-only) action=modules; shift;;
esac
K="${1:-$(uname -r)}"
real_user="${SUDO_USER:-$(stat -c %U "$here")}"

hooks="/etc/kernel/postinst.d/zz-macbook81-audio /etc/kernel/header_postinst.d/zz-macbook81-audio"
extras="/usr/lib/ladspa/mb81_eq.so /usr/local/bin/mb81-jack-switch
/etc/systemd/user/mb81-jack-switch.service
/usr/local/lib/macbook81 /etc/systemd/system/mb81-resume-audio.service
/usr/lib/systemd/system-sleep/mb81-spi-sleep /etc/systemd/system/mb81-audio-presleep.service
/etc/modprobe.d/mb81-lpss.conf
/etc/default/grub.d/mb81-s2idle.cfg"

install_modules() {
    local k="$1" b="$here/build-$1"
    for m in snd-hda-intel snd-hda-codec-generic snd-hda-codec-cirrus; do
        [[ -f $b/$m.ko ]] || { echo "missing $b/$m.ko: run ./build.sh $k" >&2; exit 1; }
    done
    install -d "/lib/modules/$k/updates/macbook81"
    install -m 0644 "$b"/snd-hda-intel.ko "$b"/snd-hda-codec-generic.ko \
        "$b"/snd-hda-codec-cirrus.ko "/lib/modules/$k/updates/macbook81/"
    depmod -a "$k"
    echo "modules installed for $k:"
    modinfo -k "$k" -n snd-hda-intel snd-hda-codec-generic snd-hda-codec-cirrus
}

if [[ $action == remove ]]; then
    rm -rf /lib/modules/*/updates/macbook81
    if [[ -f /etc/asound.conf ]] && grep -q mb81_speaker /etc/asound.conf; then
        rm -f /etc/asound.conf
    fi
    rm -f /etc/modprobe.d/macbook81-audio.conf \
          /etc/pulse/default.pa.d/macbook81-speaker.pa \
          /etc/udev/rules.d/89-macbook81-pulse-ignore.rules $hooks
    systemctl disable mb81-resume-audio.service mb81-audio-presleep.service 2>/dev/null || true
    systemctl --global disable mb81-jack-switch.service 2>/dev/null || true
    rm -rf $extras
    "$here/../apple-bt-serdev/install.sh" -r || true
    systemctl daemon-reload; update-grub
    for k in /lib/modules/*; do depmod -a "$(basename "$k")"; done
    update-initramfs -u -k all
    echo "removed. reboot to return to the stock drivers."
    exit 0
fi

if [[ $action == install ]]; then
    # WiFi: BCM4350 firmware; polkitd lets NetworkManager accept the user.
    # Build: headers, compiler, curl (kernel source), ladspa.h (EQ).
    # check.sh: hda-verb (alsa-tools).  Bluetooth: BlueZ, its PulseAudio
    # module (headphones) and DKMS (apple-bt-serdev).
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        firmware-brcm80211 polkitd "linux-headers-$K" linux-headers-amd64 \
        gcc make curl python3 ladspa-sdk alsa-tools alsa-utils \
        bluez pulseaudio-module-bluetooth dkms
    [[ -f "$here/build-$K/snd-hda-intel.ko" ]] ||
        runuser -u "$real_user" -- "$here/build.sh" "$K"
fi

install_modules "$K"
[[ $action == modules ]] && { update-initramfs -u -k "$K" || true; exit 0; }

if [[ -f /etc/asound.conf ]] && ! grep -q mb81_speaker /etc/asound.conf; then
    cp -a /etc/asound.conf "/etc/asound.conf.before-macbook81"
    echo "existing /etc/asound.conf saved as /etc/asound.conf.before-macbook81"
fi
install -m 0644 "$here/conf/macbook81-audio.conf" /etc/modprobe.d/
install -m 0644 "$here/conf/asound.conf" /etc/asound.conf
install -d /etc/pulse/default.pa.d
install -m 0644 "$here/conf/macbook81-speaker.pa" /etc/pulse/default.pa.d/
install -m 0644 "$here/conf/89-macbook81-pulse-ignore.rules" /etc/udev/rules.d/

# auto rebuild on kernel upgrade
for h in $hooks; do
    install -d "$(dirname "$h")"
    sed -e "s|@DIR@|$here|" -e "s|@USER@|$real_user|" \
        "$here/conf/zz-macbook81-audio" > "$h"
    chmod 0755 "$h"
done

# EQ (LADSPA) + headphone auto-switch (user service)
install -d /usr/lib/ladspa
gcc -O2 -Wall -fPIC -shared -o "$here/eq/mb81_eq.so" "$here/eq/mb81_eq.c" -lm
install -m 0644 "$here/eq/mb81_eq.so" /usr/lib/ladspa/
install -m 0755 "$here/conf/mb81-jack-switch" /usr/local/bin/
install -m 0644 "$here/conf/mb81-jack-switch.service" /etc/systemd/user/
systemctl --global enable mb81-jack-switch.service

# Bluetooth: the UART chip (BCM2E7C) is hidden by Apple's SSDC device and
# needs BT_WAKE high at power up: apple-bt-serdev (DKMS, loaded now)
"$here/../apple-bt-serdev/install.sh"
systemctl enable --now bluetooth.service || true

# suspend/resume: keyboard/trackpad (SPI) detach/attach, DMA off
# audio: the patched driver keeps 00:1b.0 + codec out of system-sleep PM
# (syscore), so nothing has to run on resume.
install -m 0755 "$here/resume/mb81-spi-sleep" /usr/lib/systemd/system-sleep/
install -m 0644 "$here/resume/mb81-lpss.conf" /etc/modprobe.d/
systemctl daemon-reload

# s2idle: S3 ("deep") powers the LPSS block off and the keyboard SPI does not
# come back. Kernel cmdline via grub.d drop-in.
install -d /etc/default/grub.d
echo 'GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT mem_sleep_default=s2idle"' \
    > /etc/default/grub.d/mb81-s2idle.cfg
update-grub

update-initramfs -u -k "$K"
echo "DONE. reboot (a cold boot through EFI is required; module reload is not enough)."
