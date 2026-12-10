/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * MacBook8,1 (12-inch, Early 2015) CS4208 TDM speaker support,
 * back-ported to the kernel 6.12 sound/pci/hda layout.
 *
 * Source: thomas-shirley/macbook8.1-speaker-driver
 *   patch_cirrus/patch_cirrus_macbook81_setup.h  (setup/play)
 *   patch_cirrus/patch_cirrus_a1534_pcm.h        (TDM PCM stream only)
 * Only the code paths used by MacBook8,1 are kept; the A1534 analog
 * path for other CS4208 machines is left out, so those keep stock
 * behaviour.
 *
 * Speaker = PCM device 2: converter 0x0a -> pin 0x1d, 4ch TDM, 44.1kHz.
 * GPIO4/GPIO5 (amp DFET rails) are never touched: only GPIO0 is driven.
 */

#define CS4208_VERB_SET_GPIO_MASK	0x718
#define CS4208_VERB_SET_GPIO_ENABLE	0x716
#define CS4208_VERB_SET_GPIO_DIR	0x717
#define CS4208_VERB_SET_TDM_ENABLE	0x7f0
#define CS4208_VERB_GET_TDM_ENABLE	0xff0

static void mb81_write_coef(struct hda_codec *codec,
			    unsigned int idx, unsigned int coef)
{
	snd_hda_codec_write(codec, CS4208_VENDOR_NID, 0,
			    AC_VERB_SET_COEF_INDEX, idx);
	snd_hda_codec_write(codec, CS4208_VENDOR_NID, 0,
			    AC_VERB_SET_PROC_COEF, coef);
}

static unsigned int mb81_read_coef(struct hda_codec *codec, unsigned int idx)
{
	snd_hda_codec_write(codec, CS4208_VENDOR_NID, 0,
			    AC_VERB_SET_COEF_INDEX, idx);
	return snd_hda_codec_read(codec, CS4208_VENDOR_NID, 0,
				  AC_VERB_GET_PROC_COEF, 0);
}

static void mb81_update_coef(struct hda_codec *codec, unsigned int idx,
			     unsigned int mask, unsigned int bits)
{
	unsigned int val = mb81_read_coef(codec, idx);

	mb81_write_coef(codec, idx, (val & ~mask) | bits);
}

/* Full EFI chime coefficient image (the clock-locked state EFI leaves). */
static void mb81_write_all_coefficients(struct hda_codec *codec)
{
	mb81_write_coef(codec, 0x00, 0x00c4);
	mb81_write_coef(codec, 0x02, 0x003a);
	mb81_write_coef(codec, 0x03, 0x0baa);
	mb81_write_coef(codec, 0x04, 0x0c04);
	mb81_write_coef(codec, 0x05, 0x1000);
	mb81_write_coef(codec, 0x06, 0x9f9f);
	mb81_write_coef(codec, 0x07, 0x9f9f);
	mb81_write_coef(codec, 0x08, 0x1f1f);
	mb81_write_coef(codec, 0x09, 0x1f1f);
	mb81_write_coef(codec, 0x0a, 0x1f1f);
	mb81_write_coef(codec, 0x0b, 0x1f1f);
	mb81_write_coef(codec, 0x0c, 0x9f9f);
	mb81_write_coef(codec, 0x0d, 0x9f9f);
	mb81_write_coef(codec, 0x0e, 0x9f9f);
	mb81_write_coef(codec, 0x0f, 0x9f9f);
	mb81_write_coef(codec, 0x10, 0x1f1f);
	mb81_write_coef(codec, 0x11, 0x1f1f);
	mb81_write_coef(codec, 0x12, 0x1f1f);
	mb81_write_coef(codec, 0x13, 0x1f1f);
	mb81_write_coef(codec, 0x18, 0x0400);
	mb81_write_coef(codec, 0x19, 0x0088);
	mb81_write_coef(codec, 0x1a, 0x00f3);
	mb81_write_coef(codec, 0x1b, 0x0002);
	mb81_write_coef(codec, 0x1c, 0x0103);
	mb81_write_coef(codec, 0x1d, 0x0bdf);
	mb81_write_coef(codec, 0x1e, 0x016d);
	mb81_write_coef(codec, 0x22, 0x0080);
	mb81_write_coef(codec, 0x25, 0x0001);
	mb81_write_coef(codec, 0x33, 0x0821);
	mb81_write_coef(codec, 0x34, 0x3b21);
	mb81_write_coef(codec, 0x36, 0x0034);
}

static void mb81_apply_software_workarounds(struct hda_codec *codec)
{
	mb81_write_coef(codec, 0x40, 0x9999); /* enable test mode */
	mb81_write_coef(codec, 0x50, 0x00cb);
	mb81_write_coef(codec, 0x40, 0x0000); /* disable test mode */
}

/* Drive only GPIO0 (speaker un-mute); GPIO4/5 stay as EFI set them. */
static void mb81_dfet_power_up(struct hda_codec *codec)
{
	snd_hda_codec_write(codec, codec->core.afg, 0,
			    CS4208_VERB_SET_GPIO_MASK, 0x01);
	snd_hda_codec_write(codec, codec->core.afg, 0,
			    CS4208_VERB_SET_GPIO_DIR, 0x01);
	snd_hda_codec_write(codec, codec->core.afg, 0,
			    CS4208_VERB_SET_GPIO_ENABLE, 0x09);
	snd_hda_codec_write(codec, codec->core.afg, 0,
			    AC_VERB_SET_GPIO_DATA, 0x01);
}

static int setup_macbook81(struct hda_codec *codec)
{
	codec_info(codec, "MB81: setup_macbook81\n");

	snd_hda_codec_write(codec, codec->core.afg, 0,
			    AC_VERB_SET_POWER_STATE, 0x00);
	snd_hda_codec_write(codec, CS4208_VENDOR_NID, 0,
			    AC_VERB_SET_PROC_STATE, 0x01);

	/* macOS clearRegisters() */
	mb81_write_coef(codec, 0x22, 0x0080);
	mb81_write_coef(codec, 0x2a, 0x0000);

	/* macOS initForNodeID() vendor-widget init */
	mb81_update_coef(codec, 0x03, 0xf000, 0x0000);
	mb81_update_coef(codec, 0x01, 0x03ff, 0x0000);
	mb81_update_coef(codec, 0x00, 0x0004, 0x0004);

	mb81_write_all_coefficients(codec);
	mb81_apply_software_workarounds(codec);

	/* 0x0a: CCE=1, 4ch, digital (Windows INF) */
	snd_hda_override_wcaps(codec, 0x0a, 0x00042631);

#define MB81_PIN_SET_BYTE3(nid, b3) \
	snd_hda_codec_set_pincfg(codec, nid, \
		(snd_hda_codec_get_pincfg(codec, nid) & 0x00ffffff) | ((b3) << 24))

	snd_hda_codec_set_pincfg(codec, 0x10, 0x042b20f0); /* HP jack */
	MB81_PIN_SET_BYTE3(0x11, 0x50);
	MB81_PIN_SET_BYTE3(0x12, 0x50);
	MB81_PIN_SET_BYTE3(0x13, 0x50);
	MB81_PIN_SET_BYTE3(0x14, 0x50);
	MB81_PIN_SET_BYTE3(0x15, 0x77);
	MB81_PIN_SET_BYTE3(0x16, 0x77);
	MB81_PIN_SET_BYTE3(0x17, 0x43);
	snd_hda_codec_set_pincfg(codec, 0x18, 0x04ab2050); /* headset mic */
	snd_hda_codec_set_pincfg(codec, 0x19, 0x90a00070); /* internal mic */
	MB81_PIN_SET_BYTE3(0x1a, 0x77);
	MB81_PIN_SET_BYTE3(0x1b, 0x77);
	MB81_PIN_SET_BYTE3(0x1c, 0x77);
	snd_hda_codec_set_pincfg(codec, 0x1d, 0x90400010); /* TDM speaker */
	MB81_PIN_SET_BYTE3(0x1e, 0x50);
	MB81_PIN_SET_BYTE3(0x1f, 0x50);
	MB81_PIN_SET_BYTE3(0x20, 0x50);
	MB81_PIN_SET_BYTE3(0x21, 0x43);
	MB81_PIN_SET_BYTE3(0x22, 0x43);
#undef MB81_PIN_SET_BYTE3

	snd_hda_codec_write(codec, codec->core.afg, 0,
			    CS4208_VERB_SET_GPIO_MASK, 0x01);
	snd_hda_codec_write(codec, codec->core.afg, 0,
			    CS4208_VERB_SET_GPIO_DIR, 0x01);
	snd_hda_codec_write(codec, codec->core.afg, 0,
			    CS4208_VERB_SET_GPIO_ENABLE, 0x09);

	/* TDM output enable (clearRegisters resets it) */
	snd_hda_codec_write(codec, CS4208_VENDOR_NID, 0,
			    CS4208_VERB_SET_TDM_ENABLE, 1);
	return 0;
}

static int play_macbook81(struct hda_codec *codec)
{
	snd_hda_codec_write(codec, codec->core.afg, 0,
			    AC_VERB_SET_POWER_STATE, 0x00);
	snd_hda_codec_write(codec, CS4208_VENDOR_NID, 0,
			    AC_VERB_SET_PROC_STATE, 0x01);
	mb81_write_all_coefficients(codec);
	mb81_apply_software_workarounds(codec);
	snd_hda_codec_write(codec, 0x1d, 0, AC_VERB_SET_CONNECT_SEL, 0x00);
	snd_hda_codec_write(codec, 0x1d, 0,
			    AC_VERB_SET_PIN_WIDGET_CONTROL, PIN_OUT);
	return 0;
}

/* ---- TDM speaker PCM (device 2) ---- */

static int cs_4208_tdm_pcm_open(struct hda_pcm_stream *hinfo,
				struct hda_codec *codec,
				struct snd_pcm_substream *substream)
{
	return 0;
}

static int cs_4208_tdm_pcm_prepare(struct hda_pcm_stream *hinfo,
				   struct hda_codec *codec,
				   unsigned int stream_tag,
				   unsigned int format,
				   struct snd_pcm_substream *substream)
{
	unsigned int tdm_fmt = (format & 0xfff0) | 0x03; /* force 4ch */

	/* Mirror EFI chime: 0x0a D0, stream setup once, pin OUT, TDM_EN.
	 * No converter "sync dance" (it de-syncs the TDM serializer). */
	/* The headphone DAC 0x02 keeps its stream tag after its PCM closes
	 * (lazy cleanup). If it equals ours the speaker stays silent, so
	 * clear it now (do_now also updates the converter cache). */
	__snd_hda_codec_cleanup_stream(codec, 0x02, 1);

	snd_hda_codec_write(codec, 0x0a, 0, AC_VERB_SET_POWER_STATE, AC_PWRST_D0);
	snd_hda_codec_setup_stream(codec, 0x0a, stream_tag, 0, tdm_fmt);
	snd_hda_codec_write(codec, 0x1d, 0,
			    AC_VERB_SET_PIN_WIDGET_CONTROL, PIN_OUT);
	snd_hda_codec_write(codec, CS4208_VENDOR_NID, 0,
			    CS4208_VERB_SET_TDM_ENABLE, 1);

	codec_dbg(codec, "MB81 TDM prepare: tdm_en=0x%x coef01=0x%x fmt=0x%x\n",
		  snd_hda_codec_read(codec, CS4208_VENDOR_NID, 0,
				     CS4208_VERB_GET_TDM_ENABLE, 0),
		  mb81_read_coef(codec, 0x01), tdm_fmt);
	return 0;
}

static int cs_4208_tdm_pcm_cleanup(struct hda_pcm_stream *hinfo,
				   struct hda_codec *codec,
				   struct snd_pcm_substream *substream)
{
	snd_hda_codec_cleanup_stream(codec, 0x0a);
	return 0;
}

static const struct hda_pcm_stream cs4208_pcm_tdm_playback = {
	.substreams = 1,
	.channels_min = 2,
	.channels_max = 4,
	.rates = SNDRV_PCM_RATE_44100,	/* EFI clock image is 44.1kHz only */
	.formats = SNDRV_PCM_FMTBIT_S16_LE,
	.maxbps = 16,
	.nid = 0x0a,
	.ops = {
		.open = cs_4208_tdm_pcm_open,
		.prepare = cs_4208_tdm_pcm_prepare,
		.cleanup = cs_4208_tdm_pcm_cleanup,
	},
};
