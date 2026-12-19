# NBInputMethod for XIM applications: nbime-xim (the desk, always there)
# and nbime-xim-conv (the conversion and its window, when needed).
# gmake; gmake install PREFIX=/usr/lib/nbime (or ~/Library/NBIME)
CC = cc
PREFIX ?= /usr/lib/nbime
CORE = ../core
CFLAGS += -O2 -g -Wall
XIM_PKGS = xcb xcb-xkb xcb-res xkbcommon xkbcommon-x11 xcb-imdkit
CONV_OBJS = nbime-xim-conv.o $(CORE)/nbcore.o $(CORE)/plist.o $(CORE)/romaji.o $(CORE)/engine.o

all: nbime-xim nbime-xim-conv nbimeximtest

nbime-xim: nbime-xim.c
	$(CC) $(CFLAGS) $(shell pkg-config --cflags $(XIM_PKGS)) -o $@ nbime-xim.c $(shell pkg-config --libs $(XIM_PKGS))

nbime-xim-conv.o: nbime-xim-conv.c $(CORE)/nbcore.h
	$(CC) $(CFLAGS) -I$(CORE) $(shell pkg-config --cflags gtk+-3.0) -c -o $@ nbime-xim-conv.c

$(CORE)/%.o: $(CORE)/%.c $(CORE)/nbcore.h $(CORE)/plist.h $(CORE)/romaji.h $(CORE)/engine.h
	$(CC) $(CFLAGS) -fPIC $(shell pkg-config --cflags glib-2.0) -c -o $@ $<

nbime-xim-conv: $(CONV_OBJS)
	$(CC) -o $@ $(CONV_OBJS) $(shell pkg-config --libs gtk+-3.0)

nbimeximtest: nbimeximtest.c
	$(CC) $(CFLAGS) -o $@ nbimeximtest.c -lX11 -lXtst

install: nbime-xim nbime-xim-conv
	install -d $(PREFIX)/bin
	install -m 755 nbime-xim nbime-xim-conv $(PREFIX)/bin/

clean:
	rm -f *.o $(CORE)/*.o nbime-xim nbime-xim-conv nbimeximtest
