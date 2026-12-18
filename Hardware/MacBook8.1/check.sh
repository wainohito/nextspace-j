#!/bin/bash
# check.sh — verify the MacBook8,1 speaker stack after reboot.
S() { if [[ $EUID -eq 0 ]]; then "$@"; else sudo "$@"; fi; }
echo "== kernel: $(uname -r)"
echo "== modules in use"
for m in snd_hda_intel snd_hda_codec_generic snd_hda_codec_cirrus; do
    printf '  %-24s %s\n' "$m" "$(modinfo -n $m)"
done
echo "== kernel log"
S dmesg | grep -E 'MacBook8,1|MB81|cs4208|CS4208|snd_hda|hdaudio' | tail -15
echo "== codec"
grep -m1 Codec /proc/asound/card*/codec#0 2>/dev/null
echo "  coef 0x1f (0x0 = clock locked, 0x400 = latched fault -> reboot):"
if command -v hda-verb >/dev/null; then
    S hda-verb /dev/snd/hwC1D0 0x24 SET_COEF_INDEX 0x1f >/dev/null 2>&1
    S hda-verb /dev/snd/hwC1D0 0x24 GET_PROC_COEF 0 2>/dev/null | tail -1
else
    echo "  (install alsa-tools for hda-verb)"
fi
echo "== PCM devices"
ls /proc/asound/card*/pcm* -d 2>/dev/null | xargs -n1 basename | tr '\n' ' '; echo
cat /proc/asound/pcm
echo "== PulseAudio"
pactl list short sinks
echo "default sink: $(pactl get-default-sink)"
echo "== Bluetooth"
printf '  apple-bt-serdev: %s\n' "$(lsmod | grep -q '^apple_bt_serdev' && echo loaded || echo 'NOT loaded')"
S dmesg | grep -E 'apple-bt-serdev|hci0|hci_uart_bcm' | tail -6
if command -v bluetoothctl >/dev/null; then
    bluetoothctl show 2>/dev/null | grep -E 'Controller|Powered|Discovering' || echo "  no controller"
fi
