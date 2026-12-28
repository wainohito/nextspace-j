# wmtempmon (NEXTSPACE-J): built by ../../build.sh
CC ?= gcc
CFLAGS ?= -O2 -Wall
# sensors.c is TempMon.app's (build.sh builds a copy of this directory, and
# says where that is)
TEMPMON ?= ../../../TempMon
PKGS = x11 xext xft
wmtempmon: wmtempmon.c $(TEMPMON)/sensors.c $(TEMPMON)/sensors.h
	$(CC) $(CFLAGS) -I$(TEMPMON) $(shell pkg-config --cflags $(PKGS)) -o $@ wmtempmon.c $(TEMPMON)/sensors.c $(shell pkg-config --libs $(PKGS))
clean:
	rm -f wmtempmon
