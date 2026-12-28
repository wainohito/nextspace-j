/* sensors.c - see sensors.h.
 *
 * The files stay open and are read again with pread(): no search and no
 * open() after the scan.  A key of Apple's SMC takes some 0.15 ms of CPU, the
 * other sensors 0.02 ms.
 *
 * Copyright (C) 2026 NEXTSPACE-J.  GPL-2.0-or-later. */
#define _GNU_SOURCE
#include "sensors.h"

#include <errno.h>
#include <fcntl.h>
#include <fnmatch.h>
#include <glob.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* chip and label are patterns; the first line that matches is used.  A role
   goes to the sensor whose line is the highest here.  The names of the SMC's
   keys are not documented by Apple: they are what is commonly taken for them,
   and a key that is not known is shown by its name only. */
typedef struct {
  const char *chip, *label;
  int role, group, warm, hot, slow;
  const char *en, *ja;      /* NULL: chip and label; "%s": the label */
} Known;

static const Known known[] = {
  {"coretemp", "Package*", ROLE_CPU, GROUP_PROCESSOR, 75, 90, 0, "CPU", "CPU"},
  {"amdgpu", "edge", ROLE_GPU, GROUP_PROCESSOR, 75, 90, 0, "GPU", "GPU"},
  {"nouveau", "*", ROLE_GPU, GROUP_PROCESSOR, 75, 90, 0, "GPU", "GPU"},
  {"radeon", "*", ROLE_GPU, GROUP_PROCESSOR, 75, 90, 0, "GPU", "GPU"},
  {"applesmc", "TG0D", ROLE_GPU, GROUP_PROCESSOR, 75, 90, 0, "GPU", "GPU"},
  {"applesmc", "TCGC", ROLE_GPU, GROUP_PROCESSOR, 75, 90, 0, "GPU", "GPU"},
  {"coretemp", "Core *", ROLE_NONE, GROUP_PROCESSOR, 75, 90, 0, "CPU %s", "CPU %s"},
  {"k10temp", "Tctl", ROLE_CPU, GROUP_PROCESSOR, 75, 90, 0, "CPU", "CPU"},
  {"via_cputemp", "*", ROLE_CPU, GROUP_PROCESSOR, 75, 90, 0, "CPU", "CPU"},
  {"cpu_thermal", "*", ROLE_CPU, GROUP_PROCESSOR, 70, 80, 0, "CPU", "CPU"},
  {"coretemp", "*", ROLE_CPU, GROUP_PROCESSOR, 75, 90, 0, "CPU %s", "CPU %s"},
  {"applesmc", "TC0E", ROLE_NONE, GROUP_PROCESSOR, 75, 90, 0, "CPU die (E)", "CPU ダイ (E)"},
  {"applesmc", "TC0F", ROLE_NONE, GROUP_PROCESSOR, 75, 90, 0, "CPU die (F)", "CPU ダイ (F)"},
  {"applesmc", "TC[1-8]C", ROLE_NONE, GROUP_PROCESSOR, 75, 90, 0, "CPU core", "CPU コア"},
  {"applesmc", "TCXC", ROLE_NONE, GROUP_PROCESSOR, 75, 90, 0, "CPU (PECI)", "CPU (PECI)"},
  {"applesmc", "TCSA", ROLE_NONE, GROUP_PROCESSOR, 75, 90, 0, "System agent", "システムエージェント"},
  {"applesmc", "TC0P", ROLE_NONE, GROUP_PROCESSOR, 65, 80, 1, "Near the CPU", "CPU の近く"},
  {"nvme", "Composite", ROLE_SSD, GROUP_BOARD, 60, 75, 0, "SSD", "SSD"},
  {"drivetemp", "*", ROLE_SSD, GROUP_BOARD, 50, 65, 1, "Disk", "ディスク"},
  {"pch_*", "*", ROLE_CHIPSET, GROUP_BOARD, 75, 90, 0, "Chipset", "チップセット"},
  {"applesmc", "TPCD", ROLE_CHIPSET, GROUP_BOARD, 75, 90, 1, "Chipset", "チップセット"},
  {"applesmc", "TH0[Aa]", ROLE_SSD, GROUP_BOARD, 60, 75, 1, "SSD", "SSD"},
  {"applesmc", "TM0P", ROLE_MEMORY, GROUP_BOARD, 60, 75, 1, "Near the memory", "メモリの近く"},
  {"spd5118", "*", ROLE_MEMORY, GROUP_BOARD, 60, 80, 1, "Memory", "メモリ"},
  {"jc42", "*", ROLE_MEMORY, GROUP_BOARD, 60, 80, 1, "Memory", "メモリ"},
  {"applesmc", "TW0P", ROLE_WIFI, GROUP_BOARD, 65, 80, 1, "Near Wi-Fi", "Wi-Fi の近く"},
  {"iwlwifi*", "*", ROLE_WIFI, GROUP_BOARD, 70, 85, 1, "Wi-Fi", "Wi-Fi"},
  {"applesmc", "Ts0P", ROLE_PALM, GROUP_BODY, 38, 45, 1, "Palm rest", "パームレスト"},
  {"applesmc", "Ts1P", ROLE_NONE, GROUP_BODY, 38, 45, 1, "Palm rest 2", "パームレスト 2"},
  {"applesmc", "Ts0S", ROLE_NONE, GROUP_BODY, 45, 55, 1, "Case", "本体表面"},
  {"applesmc", "TB*", ROLE_NONE, GROUP_BODY, 40, 50, 1, "Battery", "バッテリー"},
  {"applesmc", "TA*", ROLE_AIR, GROUP_BODY, 35, 45, 1, "Air", "外気"},
  {"applesmc", "*", ROLE_NONE, GROUP_OTHER, 75, 90, 1, "SMC", "SMC"},
  {"*", "*", ROLE_NONE, GROUP_OTHER, 75, 90, 1, NULL, NULL},
};
#define NKNOWN ((int)(sizeof(known) / sizeof(known[0])))

/* limits kept by the SMC, not temperatures: they never change */
static const char *const smc_limits[] = {"TsCH", "TsFD", "TsFS", "TsHS", "TsTH",
                                         "TsTP", "TsWS", NULL};

static int read_line(const char *dir, const char *name, char *buf, size_t size)
{
  char path[512];
  int fd;
  ssize_t n;

  snprintf(path, sizeof(path), "%s/%s", dir, name);
  if ((fd = open(path, O_RDONLY | O_CLOEXEC)) < 0)
    return 0;
  n = read(fd, buf, size - 1);
  close(fd);
  if (n <= 0)
    return 0;
  buf[n] = 0;
  buf[strcspn(buf, "\n")] = 0;
  return 1;
}

static int have_battery(void)
{
  glob_t g;
  int found = 0;
  char type[32], dir[512];

  if (glob("/sys/class/power_supply/*", 0, NULL, &g) == 0)
    for (size_t i = 0; i < g.gl_pathc && !found; i++) {
      snprintf(dir, sizeof(dir), "%s", g.gl_pathv[i]);
      /* (a mouse's battery has the scope "Device") */
      if (read_line(dir, "type", type, sizeof(type)) && strcmp(type, "Battery") == 0)
        found = !(read_line(dir, "scope", type, sizeof(type)) && strcmp(type, "Device") == 0);
    }
  globfree(&g);
  return found;
}

/* thousandths of a degree; 0 and errno on failure */
static int read_milli(int fd, int *milli)
{
  char buf[32], *end;
  ssize_t n = pread(fd, buf, sizeof(buf) - 1, 0);

  if (n <= 0) {
    if (n == 0)
      errno = EIO;
    return 0;
  }
  buf[n] = 0;
  *milli = (int)strtol(buf, &end, 10);
  if (end == buf) {
    errno = EIO;
    return 0;
  }
  return 1;
}

static int round_degrees(int milli)
{
  return (milli + (milli < 0 ? -500 : 500)) / 1000;
}

int sensor_read(const Sensor *s, int before)
{
  int milli, d;

  if (!read_milli(s->fd, &milli))
    return errno == ENODEV || errno == ENOENT || errno == ENXIO ? TEMP_GONE : TEMP_NONE;
  if (milli <= -50000 || milli >= 150000)
    return TEMP_NONE;
  d = milli - before * 1000;
  if (before != TEMP_NONE && d > -750 && d < 750)
    return before;
  return round_degrees(milli);
}

/* the scan keeps the order (line in known[], then as found) in here */
typedef struct {
  Sensor s;
  int line, seq;
} Found;

static int by_group(const void *a, const void *b)
{
  const Found *x = a, *y = b;

  if (x->s.group != y->s.group)
    return x->s.group - y->s.group;
  if (x->line != y->line)
    return x->line - y->line;
  return x->seq - y->seq;
}

static int number(const char *path)  /* 12 of ".../temp12_input" */
{
  return atoi(strrchr(path, '/') + 5);
}

static int by_number(const void *a, const void *b)
{
  return number(*(char *const *)a) - number(*(char *const *)b);
}

int sensors_scan(Sensor **list)
{
  glob_t chips, temps;
  Found *f = NULL;
  Sensor *out;
  int n = 0, room = 0, battery = have_battery(), taken[NROLES] = {0};

  *list = NULL;
  if (glob("/sys/class/hwmon/hwmon*", 0, NULL, &chips) != 0)
    return 0;
  for (size_t c = 0; c < chips.gl_pathc; c++) {
    char dir[512], chip[64], pattern[600];

    /* an old driver (applesmc) has its files in the device's directory */
    snprintf(dir, sizeof(dir), "%s", chips.gl_pathv[c]);
    if (!read_line(dir, "name", chip, sizeof(chip))) {
      snprintf(dir, sizeof(dir), "%s/device", chips.gl_pathv[c]);
      if (!read_line(dir, "name", chip, sizeof(chip)))
        continue;
    }
    snprintf(pattern, sizeof(pattern), "%s/temp*_input", dir);
    if (glob(pattern, 0, NULL, &temps) != 0)
      continue;
    qsort(temps.gl_pathv, temps.gl_pathc, sizeof(char *), by_number);
    for (size_t t = 0; t < temps.gl_pathc; t++) {
      const char *path = temps.gl_pathv[t];
      char file[64], label[64];
      int fd, milli, line, smc = strcmp(chip, "applesmc") == 0, skip = 0;
      const Known *k;
      Sensor *s;

      snprintf(file, sizeof(file), "temp%d_label", number(path));
      if (!read_line(dir, file, label, sizeof(label)))
        snprintf(label, sizeof(label), "%d", number(path));
      for (int i = 0; smc && smc_limits[i]; i++)
        skip |= strcmp(label, smc_limits[i]) == 0;
      if (skip || (smc && strncmp(label, "TB", 2) == 0 && !battery))
        continue;
      if ((fd = open(path, O_RDONLY | O_CLOEXEC)) < 0)
        continue;
      /* the SMC gives 0 or less for what is not there */
      if (!read_milli(fd, &milli) || milli >= 150000 || milli <= (smc ? 0 : -50000)) {
        close(fd);
        continue;
      }
      for (line = 0; line < NKNOWN - 1; line++)
        if (fnmatch(known[line].chip, chip, 0) == 0 && fnmatch(known[line].label, label, 0) == 0)
          break;
      k = &known[line];
      if (n == room) {
        Found *more = realloc(f, (room += 32) * sizeof(*f));
        if (more == NULL)
          abort();
        f = more;
      }
      f[n].line = line;
      f[n].seq = n;
      s = &f[n++].s;
      memset(s, 0, sizeof(*s));
      snprintf(s->key, sizeof(s->key), "%.20s %.26s", chip, label);
      if (k->en == NULL) {
        snprintf(s->en, sizeof(s->en), "%s", s->key);
        snprintf(s->ja, sizeof(s->ja), "%s", s->key);
      }
      else if (smc) {
        snprintf(s->en, sizeof(s->en), "%s  %.8s", k->en, label);
        snprintf(s->ja, sizeof(s->ja), "%s  %.8s", k->ja, label);
      }
      else {
        const char *p = strstr(k->en, "%s");
        if (p != NULL) {
          snprintf(s->en, sizeof(s->en), "%.*s%.40s", (int)(p - k->en), k->en, label);
          snprintf(s->ja, sizeof(s->ja), "%.*s%.40s", (int)(p - k->en), k->en, label);
        }
        else {
          snprintf(s->en, sizeof(s->en), "%s", k->en);
          snprintf(s->ja, sizeof(s->ja), "%s", k->ja);
        }
      }
      s->group = k->group;
      s->role = k->role;
      s->warm = k->warm;
      s->hot = k->hot;
      s->slow = k->slow;
      s->fd = fd;
    }
    globfree(&temps);
  }
  globfree(&chips);

  if (n == 0) {
    free(f);
    return 0;
  }
  qsort(f, n, sizeof(*f), by_group);
  if ((out = malloc(n * sizeof(*out))) == NULL)
    abort();
  for (int i = 0; i < n; i++) {
    out[i] = f[i].s;
    if (out[i].role != ROLE_NONE && taken[out[i].role]++)
      out[i].role = ROLE_NONE;
  }
  free(f);
  *list = out;
  return n;
}

void sensors_free(Sensor *list, int n)
{
  for (int i = 0; i < n; i++)
    if (list[i].fd >= 0)
      close(list[i].fd);
  free(list);
}
