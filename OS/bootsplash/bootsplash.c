/* bootsplash: the boot screens, drawn on the framebuffer.
 *
 *   bootsplash start   the daemon (bootsplash.service): waits for /dev/fb0,
 *                      shows "Loading from disk...", then on "next" the
 *                      NEXTSPACE panel whose bar fills in the time the
 *                      last starts took; on "quit" the bar is full and it
 *                      ends, leaving the picture for the X server
 *                      (started with -background none) to take over.
 *   bootsplash next    to the progress panel (bootsplash-next.service,
 *                      after basic.target)
 *   bootsplash quit    the end (before the login window)
 *   bootsplash shutdown  "Shutting down..." (bootsplash-shutdown.service,
 *                      when the computer stops)
 *
 * Only with "bootsplash" on the kernel command line (the units' condition).
 * The console is put in graphics mode so its text does not overwrite the
 * picture; if "quit" never comes (90 s), text mode is back.
 *
 * Pictures: /usr/share/bootsplash/panel-loading.ppm and panel-progress.ppm
 * (binary PPM, drawn at the center, twice or more as large on screens 2000
 * pixels high or more) and bar.txt (x y w h of the bar in the progress
 * panel); kept: /var/lib/bootsplash/duration (ms).
 *
 * Any display: the pixel format is the driver's (16, 24 or 32 bits); when a
 * firmware framebuffer (efifb, simpledrm) gives way to the real driver, the
 * picture is drawn again on the new /dev/fb0. */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/kd.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#ifndef SHARE
#define SHARE "/usr/share/bootsplash"
#endif
#define STATE "/var/lib/bootsplash"
#define PIDFILE "/run/bootsplash.pid"
#define BG 0xaaaaaau
#define BAR_FG 0x555555u

typedef struct { int w, h; uint32_t *px; } Pic;

static uint8_t *fb, *fbmap;
static size_t fblen;
static int fbw, fbh, stride, bpp, scale = 1;
static struct fb_bitfield fr, fgc, fbl; /* where red, green, blue are */
static char fbname[64];
static volatile sig_atomic_t got_next, got_quit;

static void on_sig(int s) {
	if (s == SIGUSR1) got_next = 1; else got_quit = 1;
}

static long now_ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000L + t.tv_nsec / 1000000L;
}

static int load_ppm(const char *path, Pic *p) {
	FILE *f = fopen(path, "rb");
	int maxv;
	if (!f) return -1;
	if (fscanf(f, "P6 %d %d %d", &p->w, &p->h, &maxv) != 3 || maxv != 255 ||
	    p->w <= 0 || p->h <= 0 || p->w > 4096 || p->h > 4096) {
		fclose(f);
		return -1;
	}
	fgetc(f);
	size_t n = (size_t)p->w * p->h;
	uint8_t *rgb = malloc(n * 3);
	p->px = malloc(n * 4);
	if (!rgb || !p->px || fread(rgb, 3, n, f) != n) {
		fclose(f);
		free(rgb);
		return -1;
	}
	for (size_t i = 0; i < n; i++)
		p->px[i] = (uint32_t)rgb[3 * i] << 16 | rgb[3 * i + 1] << 8 | rgb[3 * i + 2];
	free(rgb);
	fclose(f);
	return 0;
}

static uint32_t chan(uint32_t v8, const struct fb_bitfield *b) {
	return (b->length >= 8 ? v8 << (b->length - 8) : v8 >> (8 - b->length)) << b->offset;
}

static void put1(int x, int y, uint32_t c) {
	if (x < 0 || y < 0 || x >= fbw || y >= fbh) return;
	uint8_t *p = fb + (size_t)y * stride + (size_t)x * (bpp / 8);
	uint32_t v = chan(c >> 16 & 255, &fr) | chan(c >> 8 & 255, &fgc) | chan(c & 255, &fbl);
	if (bpp == 32) *(uint32_t *)p = v;
	else if (bpp == 24) { p[0] = v; p[1] = v >> 8; p[2] = v >> 16; }
	else if (bpp == 16) *(uint16_t *)p = (uint16_t)v;
}

/* x, y in screen pixels */
static void put(int x, int y, uint32_t c) { put1(x, y, c); }

static void fill(int x, int y, int w, int h, uint32_t c) {
	for (int j = y; j < y + h; j++)
		for (int i = x; i < x + w; i++)
			put(i, j, c);
}

/* The panel shown last (on this framebuffer): only its place is cleared
 * for the next one, the rest of the screen is already the background. */
static const Pic *shown_pic;

/* The panel at the center of the screen, enlarged on big screens;
 * returns its top-left corner. */
static void show(const Pic *p, int *ox, int *oy) {
	int x0 = (fbw - p->w * scale) / 2, y0 = (fbh - p->h * scale) / 2;
	if (!shown_pic) {
		fill(0, 0, fbw, fbh, BG);
	} else if (shown_pic != p) {
		const Pic *q = shown_pic;
		fill((fbw - q->w * scale) / 2, (fbh - q->h * scale) / 2, q->w * scale, q->h * scale, BG);
	}
	shown_pic = p;
	for (int j = 0; j < p->h * scale; j++)
		for (int i = 0; i < p->w * scale; i++)
			put(x0 + i, y0 + j, p->px[(j / scale) * p->w + i / scale]);
	if (ox) *ox = x0;
	if (oy) *oy = y0;
}

/* The time from "next" to "quit" the last starts took (ms), 0 if unknown. */
static long read_duration(void) {
	FILE *f = fopen(STATE "/duration", "r");
	long d = 0;
	if (f) {
		if (fscanf(f, "%ld", &d) != 1) d = 0;
		fclose(f);
	}
	return d > 300 && d < 120000 ? d : 0;
}

static void save_duration(long old, long took) {
	long d = old ? (old * 2 + took) / 3 : took; /* mostly the last ones */
	mkdir(STATE, 0755);
	FILE *f = fopen(STATE "/duration.new", "w");
	if (!f) return;
	fprintf(f, "%ld\n", d);
	if (fclose(f) == 0) rename(STATE "/duration.new", STATE "/duration");
}

static void read_fbname(char *buf, size_t n) {
	FILE *f = fopen("/sys/class/graphics/fb0/name", "r");
	buf[0] = 0;
	if (f) {
		if (!fgets(buf, (int)n, f)) buf[0] = 0;
		fclose(f);
	}
}

static void fb_close(void) {
	if (fbmap) munmap(fbmap, fblen);
	fb = fbmap = NULL;
	shown_pic = NULL;
}

/* Maps /dev/fb0; 0 when it can be drawn on. */
/* The size of the picture on the screen: the preferred mode of the first
 * connected display, the built-in one first (as bootsplash-grub).  A DRM
 * driver's framebuffer can be larger than that: i915's keeps the size of
 * the firmware's (2560x1600 on a MacBook whose panel is 2304x1440) and the
 * screen shows its top left corner. */
static int screen_mode(int *w, int *h) {
	static const char *const first[] = { "-eDP-", "-LVDS-", "-DSI-", "-" };
	for (size_t k = 0; k < sizeof first / sizeof *first; k++) {
		DIR *d = opendir("/sys/class/drm");
		struct dirent *e;
		if (!d) return -1;
		while ((e = readdir(d)) != NULL) {
			char path[300], line[64] = "";
			if (strncmp(e->d_name, "card", 4) != 0 || !strstr(e->d_name, first[k])) continue;
			snprintf(path, sizeof path, "/sys/class/drm/%.200s/status", e->d_name);
			FILE *f = fopen(path, "re");
			if (!f) continue;
			int on = fgets(line, sizeof line, f) && strcmp(line, "connected\n") == 0;
			fclose(f);
			if (!on) continue;
			snprintf(path, sizeof path, "/sys/class/drm/%.200s/modes", e->d_name);
			f = fopen(path, "re");
			if (!f) continue;
			int ok = fgets(line, sizeof line, f) && sscanf(line, "%dx%d", w, h) == 2 && *w > 0 && *h > 0;
			fclose(f);
			if (ok) { closedir(d); return 0; }
		}
		closedir(d);
	}
	return -1;
}

static int fb_open(void) {
	struct fb_var_screeninfo v;
	struct fb_fix_screeninfo fx;
	int fd = open("/dev/fb0", O_RDWR | O_CLOEXEC);
	if (fd < 0) return -1;
	if (ioctl(fd, FBIOGET_VSCREENINFO, &v) || ioctl(fd, FBIOGET_FSCREENINFO, &fx) ||
	    fx.visual != FB_VISUAL_TRUECOLOR ||
	    (v.bits_per_pixel != 32 && v.bits_per_pixel != 24 && v.bits_per_pixel != 16)) {
		close(fd);
		return -1;
	}
	/* Show this framebuffer: with the console's deferred take-over
	 * (FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER) nobody has set a DRM
	 * driver's emulated framebuffer up yet, and what we draw would stay
	 * unseen (a black screen) until the X server sets its own mode. */
	v.activate = FB_ACTIVATE_NOW | FB_ACTIVATE_FORCE;
	ioctl(fd, FBIOPUT_VSCREENINFO, &v);
	ioctl(fd, FBIOGET_VSCREENINFO, &v);
	ioctl(fd, FBIOGET_FSCREENINFO, &fx);
	fbw = v.xres; fbh = v.yres; bpp = v.bits_per_pixel; stride = fx.line_length;
	fr = v.red; fgc = v.green; fbl = v.blue;
	fblen = (size_t)stride * (v.yoffset + fbh);
	fbmap = mmap(NULL, fblen, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	close(fd);
	if (fbmap == MAP_FAILED) { fbmap = NULL; return -1; }
	fb = fbmap + (size_t)v.yoffset * stride + (size_t)v.xoffset * (bpp / 8);
	/* only the part the screen shows (screen_mode) */
	int sw, sh;
	if (screen_mode(&sw, &sh) == 0 && sw <= fbw && sh <= fbh) {
		fbw = sw;
		fbh = sh;
	}
	scale = fbh >= 2000 ? fbh / 1000 : 1;
	read_fbname(fbname, sizeof fbname);
	return 0;
}

static int signal_daemon(int sig) {
	FILE *f = fopen(PIDFILE, "r");
	int pid = 0;
	if (!f) return 0; /* not running: nothing to do */
	if (fscanf(f, "%d", &pid) != 1) pid = 0;
	fclose(f);
	if (pid > 1) kill(pid, sig);
	return 0;
}

static Pic loading, progress;
static int bx, by, bw, bh; /* the bar, in the progress panel */

static int load_pictures(void) {
	if (load_ppm(SHARE "/panel-loading.ppm", &loading) != 0 ||
	    load_ppm(SHARE "/panel-progress.ppm", &progress) != 0) {
		fprintf(stderr, "bootsplash: no pictures in " SHARE "\n");
		return -1;
	}
	FILE *g = fopen(SHARE "/bar.txt", "r");
	int ok = g && fscanf(g, "%d %d %d %d", &bx, &by, &bw, &bh) == 4;
	if (g) fclose(g);
	if (!ok) fprintf(stderr, "bootsplash: no bar.txt\n");
	return ok ? 0 : -1;
}

/* The whole picture: the loading panel, or the progress panel with the bar
 * filled to permille/1000. */
static void draw(int stage, int permille) {
	int px, py;
	if (stage == 0) {
		show(&loading, NULL, NULL);
		return;
	}
	show(&progress, &px, &py);
	int x = px + bx * scale, y = py + by * scale, w = bw * scale, h = bh * scale;
	int f = (int)((long)w * permille / 1000);
	fill(x + f, y, w - f, h, 0x969696u);
	fill(x, y, f, h, BAR_FG);
}

/* Only the bar (between full redraws). */
static void draw_bar(int permille) {
	int px = (fbw - progress.w * scale) / 2, py = (fbh - progress.h * scale) / 2;
	int f = (int)((long)bw * scale * permille / 1000);
	fill(px + bx * scale, py + by * scale, f, bh * scale, BAR_FG);
}

static int daemon_main(void) {
	if (load_pictures() != 0) return 1;
	struct sigaction sa = { 0 };
	sa.sa_handler = on_sig;
	sigaction(SIGUSR1, &sa, NULL);
	sigaction(SIGUSR2, &sa, NULL);
	sigaction(SIGTERM, &sa, NULL);
	FILE *pf = fopen(PIDFILE, "w");
	if (pf) {
		fprintf(pf, "%d\n", getpid());
		fclose(pf);
	}

	/* the framebuffer: the display driver may still be loading */
	long start = now_ms();
	while (fb_open() != 0) {
		if (got_quit || now_ms() - start > 15000) {
			unlink(PIDFILE);
			return 0;
		}
		usleep(20000);
	}
	/* the console: no text over the picture */
	int tty = open("/dev/tty1", O_RDWR | O_CLOEXEC | O_NOCTTY);
	if (tty >= 0) ioctl(tty, KDSETMODE, KD_GRAPHICS);

	int stage = 0, permille = 0;
	draw(stage, permille);
	long known = read_duration(), expect = known ? known : 5000;
	long next_at = 0, deadline = now_ms() + 90000, checked = now_ms();
	while (!got_quit && now_ms() < deadline) {
		if (got_next && stage == 0) {
			stage = 1;
			next_at = now_ms();
			draw(stage, 0);
		}
		if (stage == 1) {
			/* up to 95 % in the time the last starts took */
			long t = now_ms() - next_at;
			int p = (int)(950 * (t < expect ? t : expect) / expect);
			if (p != permille) draw_bar(permille = p);
		}
		if (now_ms() - checked >= 200) {
			/* a firmware framebuffer (efifb, simpledrm) replaced by the
			 * display driver: draw again on the new one */
			char name[64];
			struct stat st;
			checked = now_ms();
			read_fbname(name, sizeof name);
			if (strcmp(name, fbname) != 0 || stat("/dev/fb0", &st) != 0) {
				fb_close();
				if (fb_open() == 0) draw(stage, permille);
			}
		}
		usleep(40000);
	}
	if (got_quit && fb) {
		if (stage == 1) {
			save_duration(known, now_ms() - next_at);
			draw_bar(1000);   /* only the bar: no flicker */
		} else {
			draw(1, 1000);
		}
		/* left in graphics mode: the X server comes next */
	} else if (tty >= 0) {
		ioctl(tty, KDSETMODE, KD_TEXT); /* nobody came: the console back */
	}
	fb_close();
	unlink(PIDFILE);
	return 0;
}

/* bootsplash test WxH BPP OUT.ppm: draws both screens into memory, for a
 * look without a framebuffer; pictures from $BOOTSPLASH_SHARE. */
static int test_main(int argc, char **argv) {
	if (argc < 5 || sscanf(argv[2], "%dx%d", &fbw, &fbh) != 2) return 2;
	bpp = atoi(argv[3]);
	if (bpp != 32 && bpp != 24 && bpp != 16) return 2;
	if (bpp == 16) {
		fr = (struct fb_bitfield){ 11, 5, 0 }; fgc = (struct fb_bitfield){ 5, 6, 0 }; fbl = (struct fb_bitfield){ 0, 5, 0 };
	} else {
		fr = (struct fb_bitfield){ 16, 8, 0 }; fgc = (struct fb_bitfield){ 8, 8, 0 }; fbl = (struct fb_bitfield){ 0, 8, 0 };
	}
	stride = fbw * (bpp / 8);
	scale = fbh >= 2000 ? fbh / 1000 : 1;
	if (load_pictures() != 0) return 1;
	fb = calloc((size_t)stride, (size_t)fbh * 2);
	FILE *o = fopen(argv[4], "wb");
	if (!fb || !o) return 1;
	fprintf(o, "P6 %d %d 255\n", fbw, fbh * 2);
	uint8_t *mem = fb;
	for (int k = 0; k < 2; k++) {
		fb = mem + (size_t)k * stride * fbh;
		shown_pic = NULL;   /* a new, empty screen */
		draw(k, 600);
	}
	for (int y = 0; y < fbh * 2; y++)
		for (int x = 0; x < fbw; x++) {
			uint8_t *p = mem + (size_t)y * stride + (size_t)x * (bpp / 8);
			uint32_t v = bpp == 32 ? *(uint32_t *)p : bpp == 24 ? (uint32_t)(p[0] | p[1] << 8 | p[2] << 16) : *(uint16_t *)p;
			uint8_t rgb[3] = { (uint8_t)((v >> fr.offset) << (8 - fr.length)), (uint8_t)((v >> fgc.offset) << (8 - fgc.length)), (uint8_t)((v >> fbl.offset) << (8 - fbl.length)) };
			fwrite(rgb, 1, 3, o);
		}
	return fclose(o) == 0 ? 0 : 1;
}

/* The X servers (Xorg) still running: their number; sig sent to each
 * when not 0. */
static int x_servers(int sig) {
	DIR *d = opendir("/proc");
	struct dirent *e;
	int n = 0;
	if (!d) return 0;
	while ((e = readdir(d)) != NULL) {
		char path[64], comm[32] = "";
		if (e->d_name[0] < '1' || e->d_name[0] > '9') continue;
		snprintf(path, sizeof path, "/proc/%.20s/comm", e->d_name);
		FILE *f = fopen(path, "re");
		if (!f) continue;
		if (fgets(comm, sizeof comm, f) && strcmp(comm, "Xorg\n") == 0) {
			n++;
			if (sig) kill((pid_t)atoi(e->d_name), sig);
		}
		fclose(f);
	}
	closedir(d);
	return n;
}

static void x_servers_wait(int tenths) {
	for (int i = 0; i < tenths * 2 && x_servers(0) > 0; i++)
		usleep(50000);
}

/* bootsplash shutdown: "Shutting down..." (bootsplash-shutdown.service,
 * when the login window has stopped): the screen would else show again
 * what the framebuffer had last, the boot screen with its full bar.
 * The X server outlives the login window (KillMode=process) until the
 * last SIGTERM of the shutdown, when it gives the console back in text
 * mode, over the picture: with the login window gone nothing draws on it,
 * so it is stopped first. */
static int shutdown_main(void) {
	Pic sd = { 0 };
	if (load_ppm(SHARE "/panel-shutdown.ppm", &sd) != 0) return 1;
	x_servers_wait(5);                       /* it may be ending already */
	if (x_servers(SIGTERM) > 0) x_servers_wait(30);
	if (x_servers(SIGKILL) > 0) x_servers_wait(10);
	for (int i = 0; i < 50 && fb_open() != 0; i++)
		usleep(20000);   /* the X server may still be giving it back */
	if (!fb) return 0;
	int tty = open("/dev/tty1", O_RDWR | O_CLOEXEC | O_NOCTTY);
	if (tty >= 0) {
		ioctl(tty, KDSETMODE, KD_GRAPHICS);
		close(tty);
	}
	show(&sd, NULL, NULL);
	fb_close();
	return 0;
}

/* bootsplash grub-image WxH OUT.tga: GRUB's picture ("Testing system...",
 * panel-testing.ppm at the center of a WxH screen), RLE-compressed TGA. */
static void tga_put(FILE *o, const uint32_t *row, int w) {
	for (int x = 0; x < w;) {
		int n = 1;
		while (x + n < w && n < 128 && row[x + n] == row[x]) n++;
		if (n > 1) {
			fputc(0x80 | (n - 1), o);
			fputc(row[x] & 255, o); fputc(row[x] >> 8 & 255, o); fputc(row[x] >> 16 & 255, o);
		} else {
			while (x + n < w && n < 128 && !(x + n + 1 < w && row[x + n] == row[x + n + 1])) n++;
			fputc(n - 1, o);
			for (int k = 0; k < n; k++) {
				fputc(row[x + k] & 255, o); fputc(row[x + k] >> 8 & 255, o); fputc(row[x + k] >> 16 & 255, o);
			}
		}
		x += n;
	}
}

static int grub_image_main(int argc, char **argv) {
	Pic t = { 0 };
	int w, h;
	if (argc < 4 || sscanf(argv[2], "%dx%d", &w, &h) != 2 || w < 320 || h < 200 || w > 8192 || h > 8192)
		return 2;
	if (load_ppm(SHARE "/panel-testing.ppm", &t) != 0) {
		fprintf(stderr, "bootsplash: no panel-testing.ppm in " SHARE "\n");
		return 1;
	}
	int sc = h >= 2000 ? h / 1000 : 1;
	int x0 = (w - t.w * sc) / 2, y0 = (h - t.h * sc) / 2;
	uint32_t *row = malloc(sizeof *row * w);
	FILE *o = fopen(argv[3], "wb");
	if (!row || !o) return 1;
	uint8_t hd[18] = { 0, 0, 10 };       /* RLE true color */
	hd[12] = w & 255; hd[13] = w >> 8; hd[14] = h & 255; hd[15] = h >> 8;
	hd[16] = 24; hd[17] = 0;             /* 24 bits, rows from the bottom */
	fwrite(hd, 1, sizeof hd, o);
	for (int y = h - 1; y >= 0; y--) {
		for (int x = 0; x < w; x++) {
			int i = (x - x0) / sc, j = (y - y0) / sc;
			row[x] = x >= x0 && y >= y0 && i < t.w && j < t.h ? t.px[j * t.w + i] : BG;
		}
		tga_put(o, row, w);
	}
	free(row);
	return fclose(o) == 0 ? 0 : 1;
}

int main(int argc, char **argv) {
	const char *cmd = argc > 1 ? argv[1] : "";
	if (strcmp(cmd, "start") == 0) return daemon_main();
	if (strcmp(cmd, "shutdown") == 0) return shutdown_main();
	if (strcmp(cmd, "test") == 0) return test_main(argc, argv);
	if (strcmp(cmd, "grub-image") == 0) return grub_image_main(argc, argv);
	if (strcmp(cmd, "next") == 0) return signal_daemon(SIGUSR1);
	if (strcmp(cmd, "quit") == 0) return signal_daemon(SIGUSR2);
	fprintf(stderr, "usage: bootsplash start|next|quit|shutdown\n"
	                "       bootsplash grub-image WxH OUT.tga\n"
	                "       bootsplash test WxH BPP OUT.ppm\n");
	return 2;
}
