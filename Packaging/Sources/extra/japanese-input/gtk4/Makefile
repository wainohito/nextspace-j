# NBInputMethod for GTK 4: libim-nbime.so (a GIO module, extension point
# gtk-im-module), and nbimegtk4test.
# gmake; gmake install PREFIX=/usr/lib/nbime
CC = cc
PREFIX ?= /usr/lib/nbime
# GTK_PATH=$(PREFIX)/lib/gtk: GTK 4 looks in its 4.0.0/immodules
GTKDIR = $(PREFIX)/lib/gtk/4.0.0/immodules
CORE = ../core
CFLAGS += -O2 -g -Wall -fPIC -I$(CORE) $(shell pkg-config --cflags gtk4 gtk4-x11 cairo-xlib)
LIBS = $(shell pkg-config --libs gtk4 gtk4-x11 cairo-xlib) -lX11
# the core again, here (../gtk builds it for GTK 3)
COREOBJS = nbcore.o plist.o romaji.o engine.o
OBJS = im-nbime4.o $(COREOBJS)

all: libim-nbime.so nbimegtk4test

libim-nbime.so: $(OBJS)
	$(CC) -shared -o $@ $(OBJS) $(LIBS)

%.o: $(CORE)/%.c $(CORE)/nbcore.h $(CORE)/plist.h $(CORE)/romaji.h $(CORE)/engine.h
	$(CC) $(CFLAGS) -c -o $@ $<

im-nbime4.o: im-nbime4.c $(CORE)/nbcore.h

nbimegtk4test: nbimegtk4test.c
	$(CC) $(CFLAGS) -o $@ nbimegtk4test.c $(LIBS) -lXtst

# a directory for GTK_PATH, to try the module uninstalled
test-path: libim-nbime.so
	mkdir -p test-path/4.0.0/immodules
	cp libim-nbime.so test-path/4.0.0/immodules/

install: libim-nbime.so
	install -d $(GTKDIR)
	install -m 644 libim-nbime.so $(GTKDIR)/

clean:
	rm -rf *.o libim-nbime.so nbimegtk4test test-path
