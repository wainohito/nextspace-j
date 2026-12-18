# wmbtmon (NEXTSPACE-J): built by ../../build.sh
CC ?= gcc
CFLAGS ?= -O2 -Wall
PKGS = x11 xext xft gio-2.0
wmbtmon: wmbtmon.c
	$(CC) $(CFLAGS) $(shell pkg-config --cflags $(PKGS)) -o $@ $< $(shell pkg-config --libs $(PKGS)) -lm
clean:
	rm -f wmbtmon
