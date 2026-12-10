/*
 * Workspace window manager: volume, display brightness and keyboard
 * backlight keys.
 *
 * - Volume: the default PulseAudio sink (@DEFAULT_SINK@, so it follows
 *   whatever output is active), via pactl. 16 steps like a Mac;
 *   Shift+Alternate gives quarter steps. Changing the volume unmutes.
 * - Display brightness / keyboard backlight: through systemd-logind
 *   (Session.SetBrightness), which lets the user of the active session
 *   change them without root. Falls back to writing sysfs directly.
 *
 * The work runs on a serial queue so the event loop never waits for it and
 * repeated presses apply in order. Children are always read to EOF instead of
 * being waited for: the WM's SIGCHLD handler reaps every child itself.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>

#include <X11/Xlib.h>
#include <X11/XKBlib.h>
#include <X11/XF86keysym.h>

#include <dispatch/dispatch.h>

#include <core/log_utils.h>

#include "WM.h"
#include "mediakeys.h"

#define VOLUME_NORM 65536 /* PA_VOLUME_NORM: 100% */
#define VOLUME_STEP (VOLUME_NORM / 16)
#define LEVEL_STEPS 16

typedef enum {
  MK_NONE,
  MK_VOLUME_UP,
  MK_VOLUME_DOWN,
  MK_VOLUME_MUTE,
  MK_BRIGHTNESS_UP,
  MK_BRIGHTNESS_DOWN,
  MK_KBD_BRIGHTNESS_UP,
  MK_KBD_BRIGHTNESS_DOWN,
  MK_KBD_BRIGHTNESS_TOGGLE
} WMediaKeyAction;

static struct {
  KeySym keysym;
  WMediaKeyAction action;
} media_keys[] = {
    {XF86XK_AudioRaiseVolume, MK_VOLUME_UP},
    {XF86XK_AudioLowerVolume, MK_VOLUME_DOWN},
    {XF86XK_AudioMute, MK_VOLUME_MUTE},
    {XF86XK_MonBrightnessUp, MK_BRIGHTNESS_UP},
    {XF86XK_MonBrightnessDown, MK_BRIGHTNESS_DOWN},
    {XF86XK_KbdBrightnessUp, MK_KBD_BRIGHTNESS_UP},
    {XF86XK_KbdBrightnessDown, MK_KBD_BRIGHTNESS_DOWN},
    {XF86XK_KbdLightOnOff, MK_KBD_BRIGHTNESS_TOGGLE},
};
#define MEDIA_KEYS_COUNT (sizeof(media_keys) / sizeof(media_keys[0]))

static dispatch_queue_t media_q;

/* Run a shell command and read its output to EOF (= the command finished).
   Returns the first line of output in `out` if given. */
static void _run(const char *cmd, char *out, size_t out_size)
{
  FILE *fp;
  char line[512];

  if (out && out_size) {
    out[0] = '\0';
  }
  fp = popen(cmd, "r");
  if (fp == NULL) {
    WMLogWarning("media keys: cannot run: %s", cmd);
    return;
  }
  while (fgets(line, sizeof(line), fp) != NULL) {
    if (out && out_size && out[0] == '\0') {
      strncpy(out, line, out_size - 1);
      out[out_size - 1] = '\0';
    }
  }
  pclose(fp); /* may fail with ECHILD: the SIGCHLD handler reaped it */
}

/* --- Volume --------------------------------------------------------------- */

static void _changeVolume(int delta)
{
  char out[512], cmd[128];
  char *p;
  long volume;

  /* "Volume: front-left: 39321 /  60% / -13.31 dB,   front-right: ..." */
  _run("LC_ALL=C pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null", out, sizeof(out));
  p = strstr(out, "Volume:");
  if (p == NULL || (p = strchr(p + 7, ':')) == NULL) {
    WMLogWarning("media keys: cannot read the volume (is PulseAudio running?)");
    return;
  }
  volume = strtol(p + 1, NULL, 10) + delta;
  if (volume < 0) {
    volume = 0;
  } else if (volume > VOLUME_NORM) {
    volume = VOLUME_NORM;
  }
  snprintf(cmd, sizeof(cmd),
           "pactl set-sink-mute @DEFAULT_SINK@ 0; pactl set-sink-volume @DEFAULT_SINK@ %ld",
           volume);
  _run(cmd, NULL, 0);
}

static void _toggleMute(void)
{
  _run("pactl set-sink-mute @DEFAULT_SINK@ toggle", NULL, 0);
}

/* --- Brightness ----------------------------------------------------------- */

static long _readLong(const char *dir, const char *name)
{
  char path[512];
  FILE *fp;
  long value = -1;

  snprintf(path, sizeof(path), "%s/%s", dir, name);
  if ((fp = fopen(path, "r")) != NULL) {
    if (fscanf(fp, "%ld", &value) != 1) {
      value = -1;
    }
    fclose(fp);
  }
  return value;
}

/* The display backlight to use: the kernel documentation says to prefer
   "firmware", then "platform", then "raw". */
static Bool _findBacklight(char *name, size_t size)
{
  static const char *types[] = {"firmware", "platform", "raw"};
  int best = 3;
  DIR *dir;
  struct dirent *entry;
  char path[512], type[32];
  FILE *fp;
  int i;

  name[0] = '\0';
  if ((dir = opendir("/sys/class/backlight")) == NULL) {
    return False;
  }
  while ((entry = readdir(dir)) != NULL) {
    if (entry->d_name[0] == '.') {
      continue;
    }
    snprintf(path, sizeof(path), "/sys/class/backlight/%s/type", entry->d_name);
    type[0] = '\0';
    if ((fp = fopen(path, "r")) != NULL) {
      if (fgets(type, sizeof(type), fp) == NULL) {
        type[0] = '\0';
      }
      fclose(fp);
    }
    type[strcspn(type, "\n")] = '\0';
    for (i = 0; i < best; i++) {
      if (strcmp(type, types[i]) == 0) {
        best = i;
        strncpy(name, entry->d_name, size - 1);
        name[size - 1] = '\0';
        break;
      }
    }
  }
  closedir(dir);
  return name[0] != '\0';
}

/* The keyboard backlight: the LED class device named "*::kbd_backlight". */
static Bool _findKeyboardBacklight(char *name, size_t size)
{
  DIR *dir;
  struct dirent *entry;

  name[0] = '\0';
  if ((dir = opendir("/sys/class/leds")) == NULL) {
    return False;
  }
  while ((entry = readdir(dir)) != NULL) {
    if (strstr(entry->d_name, "kbd_backlight") != NULL) {
      strncpy(name, entry->d_name, size - 1);
      name[size - 1] = '\0';
      break;
    }
  }
  closedir(dir);
  return name[0] != '\0';
}

/* subsystem: "backlight" or "leds" */
static void _setLevel(const char *subsystem, const char *name, long value)
{
  char cmd[512], out[512], path[512];
  FILE *fp;

  /* Names come from readdir() of sysfs; refuse anything unusual for the shell. */
  if (strspn(name, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-:.") !=
      strlen(name)) {
    return;
  }
  snprintf(cmd, sizeof(cmd),
           "busctl call org.freedesktop.login1 /org/freedesktop/login1/session/auto "
           "org.freedesktop.login1.Session SetBrightness ssu %s '%s' %ld 2>&1 && echo OK",
           subsystem, name, value);
  _run(cmd, out, sizeof(out));
  if (strncmp(out, "OK", 2) == 0) {
    return;
  }
  /* No logind session (or too old): try sysfs, writable with a udev rule. */
  snprintf(path, sizeof(path), "/sys/class/%s/%s/brightness", subsystem, name);
  if ((fp = fopen(path, "w")) != NULL) {
    fprintf(fp, "%ld\n", value);
    fclose(fp);
  } else {
    WMLogWarning("media keys: cannot set %s brightness: %s", name, out);
  }
}

/* direction: +1 / -1 one step; 0 toggles off <-> previous level */
static void _changeLevel(const char *subsystem, const char *name, int direction, long minimum)
{
  static long kbd_saved_level = -1;
  char dir[512];
  long max, current, step, value;

  snprintf(dir, sizeof(dir), "/sys/class/%s/%s", subsystem, name);
  max = _readLong(dir, "max_brightness");
  current = _readLong(dir, "brightness");
  if (max <= 0 || current < 0) {
    return;
  }

  if (direction == 0) {
    if (current > 0) {
      kbd_saved_level = current;
      value = 0;
    } else {
      value = (kbd_saved_level > 0) ? kbd_saved_level : max / 2;
    }
  } else {
    step = max / LEVEL_STEPS;
    if (step < 1) {
      step = 1;
    }
    value = current + direction * step;
    if (value > max) {
      value = max;
    }
    if (value < minimum) {
      value = minimum;
    }
  }
  if (value != current) {
    _setLevel(subsystem, name, value);
  }
}

static void _changeDisplayBrightness(int direction)
{
  char name[256];

  if (_findBacklight(name, sizeof(name))) {
    /* never go fully dark: 0 turns some panels off */
    _changeLevel("backlight", name, direction, 1);
  }
}

static void _changeKeyboardBrightness(int direction)
{
  char name[256];

  if (_findKeyboardBacklight(name, sizeof(name))) {
    _changeLevel("leds", name, direction, 0);
  }
}

/* --- Keys ----------------------------------------------------------------- */

static WMediaKeyAction _actionForKeycode(KeyCode keycode)
{
  KeySym keysym = XkbKeycodeToKeysym(dpy, keycode, 0, 0);
  size_t i;

  if (keysym == NoSymbol) {
    return MK_NONE;
  }
  for (i = 0; i < MEDIA_KEYS_COUNT; i++) {
    if (media_keys[i].keysym == keysym) {
      return media_keys[i].action;
    }
  }
  return MK_NONE;
}

void wMediaKeysGrab(Window root_win)
{
  size_t i;
  KeyCode keycode;

  if (media_q == NULL) {
    media_q = dispatch_queue_create("ns.workspace.mediakeys", DISPATCH_QUEUE_SERIAL);
  }
  for (i = 0; i < MEDIA_KEYS_COUNT; i++) {
    keycode = XKeysymToKeycode(dpy, media_keys[i].keysym);
    if (keycode != 0) {
      XGrabKey(dpy, keycode, AnyModifier, root_win, False, GrabModeAsync, GrabModeAsync);
    }
  }
}

Bool wMediaKeysHandleKeyPress(XKeyEvent *event)
{
  WMediaKeyAction action = _actionForKeycode(event->keycode);
  int fine = (event->state & ShiftMask) && (event->state & Mod1Mask);
  int volume_step = fine ? VOLUME_STEP / 4 : VOLUME_STEP;

  if (action == MK_NONE || media_q == NULL) {
    return False;
  }

  dispatch_async(media_q, ^{
    switch (action) {
      case MK_VOLUME_UP:
        _changeVolume(volume_step);
        break;
      case MK_VOLUME_DOWN:
        _changeVolume(-volume_step);
        break;
      case MK_VOLUME_MUTE:
        _toggleMute();
        break;
      case MK_BRIGHTNESS_UP:
        _changeDisplayBrightness(1);
        break;
      case MK_BRIGHTNESS_DOWN:
        _changeDisplayBrightness(-1);
        break;
      case MK_KBD_BRIGHTNESS_UP:
        _changeKeyboardBrightness(1);
        break;
      case MK_KBD_BRIGHTNESS_DOWN:
        _changeKeyboardBrightness(-1);
        break;
      case MK_KBD_BRIGHTNESS_TOGGLE:
        _changeKeyboardBrightness(0);
        break;
      default:
        break;
    }
  });
  return True;
}
