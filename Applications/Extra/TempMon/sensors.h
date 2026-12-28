/* sensors.h - the temperature sensors of Linux's hwmon, for TempMon.app and
 * the wmtempmon dockapp (NEXTSPACE-J).
 *
 * Copyright (C) 2026 NEXTSPACE-J.  GPL-2.0-or-later. */
#ifndef TEMPMON_SENSORS_H
#define TEMPMON_SENSORS_H

/* what the dockapp shows: the first four, then the other four */
enum { ROLE_CPU, ROLE_GPU, ROLE_SSD, ROLE_CHIPSET,
       ROLE_MEMORY, ROLE_WIFI, ROLE_PALM, ROLE_AIR, NROLES, ROLE_NONE = -1 };

enum { GROUP_PROCESSOR, GROUP_BOARD, GROUP_BODY, GROUP_OTHER, NSENSORGROUPS };

typedef struct {
  char key[48];       /* "applesmc TC0P", "coretemp Core 0" */
  char en[64], ja[64];
  int group, role;    /* role: of the best sensor for it only */
  int warm, hot;      /* degrees C from which it is shown so */
  int slow;           /* changes slowly: need not be read every time */
  int fd;
} Sensor;

#define TEMP_NONE (-1000)      /* no value now */
#define TEMP_GONE (-1001)      /* the device is gone: scan again */

/* All sensors with a believable value, by group; returns their number */
int sensors_scan(Sensor **list);
void sensors_free(Sensor *list, int n);

/* The temperature in whole degrees C.  `before` is what is shown now (or
   TEMP_NONE): it is kept until the sensor is clearly past it, so that a value
   between two degrees does not have the display redrawn all the time. */
int sensor_read(const Sensor *s, int before);

#endif
