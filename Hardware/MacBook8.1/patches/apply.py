#!/usr/bin/env python3
"""Apply the MacBook8,1 speaker changes to a kernel 6.12 sound/pci/hda tree.

Back-port of thomas-shirley/macbook8.1-speaker-driver (written for the
6.17+ sound/hda layout) to the 6.12 layout:
  (A) hda_intel.c    : attach to the running EFI link without link reset
  (C) patch_cirrus.c : MacBook8,1 fixup, EFI coef image, TDM speaker PCM
  (D) hda_generic.c  : skip input-path / init_digital bring-up on CS4208
Every edit is anchor based and fails loudly if the anchor is missing.

usage: apply.py <hda-dir>
"""
import sys
from pathlib import Path

hda = Path(sys.argv[1])


def edit(path, pairs):
    p = hda / path
    s = p.read_text()
    for old, new in pairs:
        n = s.count(old)
        if n != 1:
            sys.exit(f"{path}: anchor found {n} times:\n{old}")
        s = s.replace(old, new, 1)
    p.write_text(s)
    print(f"patched {path}")


# ---------------------------------------------------------------- (A) intel
edit("hda_intel.c", [(
    "\thda_intel_init_chip(chip, (probe_only[dev] & 2) == 0);\n",
    """\t/*
\t * MacBook8,1 (PCH 8086:9ca0, ssid 8086:7270, CS4208): EFI leaves the
\t * codec clock locked (coef 0x1f == 0). The link reset at probe latches
\t * a clock fault (0x1f -> 0x400) -> silent speakers. Attach to the
\t * running EFI link without a full reset.
\t */
\tif (pci->subsystem_vendor == 0x8086 &&
\t    pci->subsystem_device == 0x7270 && pci->device == 0x9ca0) {
\t\tdev_info(card->dev,
\t\t\t "MacBook8,1: attaching to running EFI link without reset\\n");
\t\thda_intel_init_chip(chip, false);
\t\t/* Keep system sleep away from this controller: any link
\t\t * reset / D3 loses the EFI amp setup (silent until reboot).
\t\t * s2idle keeps it powered, so it simply stays as it is. */
\t\tdev_pm_syscore_device(&pci->dev, true);
\t\tif (!azx_bus(chip)->codec_mask)
\t\t\tazx_bus(chip)->codec_mask = 1; /* CS4208 is codec 0 */
\t} else {
\t\thda_intel_init_chip(chip, (probe_only[dev] & 2) == 0);
\t}
"""),
])

# -------------------------------------------------------------- (D) generic
edit("hda_generic.c", [
    ("#include <linux/leds.h>\n",
     "#include <linux/leds.h>\n#include <linux/dmi.h>\n"),
    ("int snd_hda_gen_init(struct hda_codec *codec)\n{",
     "/* MacBook8,1 Cirrus CS4208 codec vendor id */\n"
     "#define MB81_CS4208_VENDOR_ID 0x10134208\n\n"
     "int snd_hda_gen_init(struct hda_codec *codec)\n{"),
    ("""\tinit_aamix_paths(codec);
\tinit_analog_input(codec);
\tinit_input_src(codec);
\tinit_digital(codec);
""",
     """\t/* MB81: on CS4208 the input paths share the PLL clock domain with the
\t * TDM speaker DAC and init_digital rewrites the shared converter 0x0a;
\t * both latch the codec clock fault (coef 0x1f=0x400). Skip them (on
\t * the MacBook8,1 only: the later ones have a CS4208 too). */
\tif (codec->core.vendor_id != MB81_CS4208_VENDOR_ID ||
\t    !dmi_match(DMI_PRODUCT_NAME, "MacBook8,1")) {
\t\tinit_aamix_paths(codec);
\t\tinit_analog_input(codec);
\t\tinit_input_src(codec);
\t\tinit_digital(codec);
\t}
"""),
])

# --------------------------------------------------------------- (C) cirrus
edit("patch_cirrus.c", [
    ("#include <linux/pci.h>\n",
     "#include <linux/pci.h>\n#include <linux/dmi.h>\n"),
    # spec flag
    ("""\tint (*spdif_sw_put)(struct snd_kcontrol *kcontrol,
\t\t\t    struct snd_ctl_elem_value *ucontrol);
};
""",
     """\tint (*spdif_sw_put)(struct snd_kcontrol *kcontrol,
\t\t\t    struct snd_ctl_elem_value *ucontrol);
\tint is_macbook81;
};
"""),
    # pull in the MB81 code once CS4208_VENDOR_NID is defined
    ("\nstatic void cs_automute(struct hda_codec *codec)\n",
     '\n#include "patch_cirrus_mb81.h"\n\n'
     "static void cs_automute(struct hda_codec *codec)\n"),
    # automute: only ever toggle GPIO0 on MB81
    ("""\tif (spec->gpio_eapd_hp || spec->gpio_eapd_speaker) {
\t\tif (spec->gen.automute_speaker)
\t\t\tspec->gpio_data = spec->gen.hp_jack_present ?
\t\t\t\tspec->gpio_eapd_hp : spec->gpio_eapd_speaker;
\t\telse
""",
     """\tif (spec->gpio_eapd_hp || spec->gpio_eapd_speaker) {
\t\tif (spec->is_macbook81)
\t\t\tspec->gpio_data = (spec->gen.automute_speaker &&
\t\t\t\t\t   spec->gen.hp_jack_present) ? 0x00 : 0x01;
\t\telse if (spec->gen.automute_speaker)
\t\t\tspec->gpio_data = spec->gen.hp_jack_present ?
\t\t\t\tspec->gpio_eapd_hp : spec->gpio_eapd_speaker;
\t\telse
"""),
    # init: drive codec into EFI chime state
    ("""\tsnd_hda_gen_init(codec);

\tif (spec->gpio_mask) {
\t\tsnd_hda_codec_write(codec, 0x01, 0, AC_VERB_SET_GPIO_MASK,
\t\t\t\t    spec->gpio_mask);
\t\tsnd_hda_codec_write(codec, 0x01, 0, AC_VERB_SET_GPIO_DIRECTION,
\t\t\t\t    spec->gpio_dir);
\t\tsnd_hda_codec_write(codec, 0x01, 0, AC_VERB_SET_GPIO_DATA,
\t\t\t\t    spec->gpio_data);
\t}

\tif (spec->vendor_nid == CS420X_VENDOR_NID) {
\t\tinit_input_coef(codec);
\t\tinit_digital_coef(codec);
\t}

\treturn 0;
}
""",
     """\tsnd_hda_gen_init(codec);

\tif (spec->is_macbook81) {
\t\t/* EFI chime state; charge pump deliberately NOT enabled. */
\t\tplay_macbook81(codec);
\t\tmb81_dfet_power_up(codec);
\t\t/* internal mic: pin 0x19 in, ADC 0x06 mux -> index 2 */
\t\tsnd_hda_codec_write(codec, 0x19, 0,
\t\t\t\t    AC_VERB_SET_PIN_WIDGET_CONTROL, PIN_IN);
\t\tsnd_hda_codec_write(codec, 0x06, 0,
\t\t\t\t    AC_VERB_SET_CONNECT_SEL, 0x02);
\t} else if (spec->gpio_mask) {
\t\tsnd_hda_codec_write(codec, 0x01, 0, AC_VERB_SET_GPIO_MASK,
\t\t\t\t    spec->gpio_mask);
\t\tsnd_hda_codec_write(codec, 0x01, 0, AC_VERB_SET_GPIO_DIRECTION,
\t\t\t\t    spec->gpio_dir);
\t\tsnd_hda_codec_write(codec, 0x01, 0, AC_VERB_SET_GPIO_DATA,
\t\t\t\t    spec->gpio_data);
\t}

\tif (spec->vendor_nid == CS420X_VENDOR_NID) {
\t\tinit_input_coef(codec);
\t\tinit_digital_coef(codec);
\t}

\treturn 0;
}

/* add PCM device 2 = TDM speaker (converter 0x0a -> pin 0x1d) on MB81 */
static int cs_mb81_build_pcms(struct hda_codec *codec)
{
\tstruct cs_spec *spec = codec->spec;
\tstruct hda_pcm *info;
\tint err;

\terr = snd_hda_gen_build_pcms(codec);
\tif (err < 0 || !spec->is_macbook81)
\t\treturn err;

\tinfo = snd_hda_codec_pcm_new(codec, "CS4208 Speaker");
\tif (!info)
\t\treturn -ENOMEM;
\tinfo->stream[SNDRV_PCM_STREAM_PLAYBACK] = cs4208_pcm_tdm_playback;
\tinfo->stream[SNDRV_PCM_STREAM_PLAYBACK].nid = 0x0a;
\tinfo->pcm_type = HDA_PCM_TYPE_AUDIO;
\treturn 0;
}
"""),
    ("""static const struct hda_codec_ops cs_patch_ops = {
\t.build_controls = cs_build_controls,
\t.build_pcms = snd_hda_gen_build_pcms,
""",
     """static const struct hda_codec_ops cs_patch_ops = {
\t.build_controls = cs_build_controls,
\t.build_pcms = cs_mb81_build_pcms,
"""),
    # fixup id
    ("\tCS4208_GPIO0,\n};\n", "\tCS4208_GPIO0,\n\tCS4208_MB81,\n};\n"),
    ('\tSND_PCI_QUIRK(0x106b, 0x7200, "MacBookAir 6,2", CS4208_MBA6),\n',
     '\tSND_PCI_QUIRK(0x106b, 0x7200, "MacBookAir 6,2", CS4208_MBA6),\n'
     '\tSND_PCI_QUIRK(0x106b, 0x6400, "MacBook8,1", CS4208_MB81),\n'),
    ("static const struct hda_fixup cs4208_fixups[];\n",
     """/* MacBook8,1: GPIO0 is the only pin driven; GPIO4/5 left as EFI set them */
static void cs4208_fixup_mb81(struct hda_codec *codec,
\t\t\t      const struct hda_fixup *fix, int action)
{
\tif (action == HDA_FIXUP_ACT_PRE_PROBE) {
\t\tstruct cs_spec *spec = codec->spec;

\t\tspec->gpio_eapd_hp = 0;
\t\tspec->gpio_eapd_speaker = 1;
\t\tspec->gpio_mask = 0x01;
\t\tspec->gpio_dir = 0x01;
\t\tspec->gpio_data = 0x01;
\t}
}

static const struct hda_fixup cs4208_fixups[];
"""),
    ("""\tsnd_hda_pick_fixup(codec, NULL, cs4208_mac_fixup_tbl, cs4208_fixups);
\tif (codec->fixup_id == HDA_FIXUP_ID_NOT_SET)
\t\tcodec->fixup_id = CS4208_GPIO0; /* default fixup */
""",
     """\tsnd_hda_pick_fixup(codec, NULL, cs4208_mac_fixup_tbl, cs4208_fixups);
\t/* DMI fallback: SSID may be lost after a driver reload */
\tif (codec->fixup_id == HDA_FIXUP_ID_NOT_SET &&
\t    dmi_match(DMI_PRODUCT_NAME, "MacBook8,1"))
\t\tcodec->fixup_id = CS4208_MB81;
\tif (codec->fixup_id == HDA_FIXUP_ID_NOT_SET)
\t\tcodec->fixup_id = CS4208_GPIO0; /* default fixup */
"""),
    ("""\t[CS4208_GPIO0] = {
\t\t.type = HDA_FIXUP_FUNC,
\t\t.v.func = cs4208_fixup_gpio0,
\t},
""",
     """\t[CS4208_GPIO0] = {
\t\t.type = HDA_FIXUP_FUNC,
\t\t.v.func = cs4208_fixup_gpio0,
\t},
\t[CS4208_MB81] = {
\t\t.type = HDA_FIXUP_FUNC,
\t\t.v.func = cs4208_fixup_mb81,
\t},
"""),
    # probe
    ("""\t/* exclude NID 0x10 (HP) from output volumes due to different steps */
\tspec->gen.out_vol_mask = 1ULL << 0x10;

\tsnd_hda_pick_fixup(codec, cs4208_models, cs4208_fixup_tbl,
""",
     """\t/* exclude NID 0x10 (HP) from output volumes due to different steps */
\tspec->gen.out_vol_mask = 1ULL << 0x10;

\tif (codec->core.subsystem_id == 0x106b6400 ||
\t    dmi_match(DMI_PRODUCT_NAME, "MacBook8,1")) {
\t\tspec->is_macbook81 = 1;
\t\t/* no system-sleep PM for the codec either (keeps amp state) */
\t\tdev_pm_syscore_device(hda_codec_dev(codec), true);
\t\terr = setup_macbook81(codec);
\t\tif (err < 0)
\t\t\tgoto error;
\t}

\tsnd_hda_pick_fixup(codec, cs4208_models, cs4208_fixup_tbl,
"""),
])
print("all patches applied")
