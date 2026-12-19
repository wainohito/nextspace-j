# NBInputMethod for GTK 3: im-nbime.so, and nbimegtktest (test/).
# gmake; gmake install PREFIX=/Local/Library/NBIME (or ~/Library/NBIME)
CC = cc
PREFIX ?= /usr/lib/nbime
GTKDIR = $(PREFIX)/lib/gtk-3.0
CORE = ../core
CFLAGS += -O2 -g -Wall -fPIC -I$(CORE) $(shell pkg-config --cflags gtk+-3.0)
LIBS = $(shell pkg-config --libs gtk+-3.0)
# Debian keeps the tool out of PATH.
QUERY = $(firstword $(shell command -v gtk-query-immodules-3.0) $(wildcard /usr/lib/*/libgtk-3-0t64/gtk-query-immodules-3.0 /usr/lib/*/libgtk-3-0/gtk-query-immodules-3.0))
OBJS = im-nbime.o $(CORE)/nbcore.o $(CORE)/plist.o $(CORE)/romaji.o $(CORE)/engine.o

all: im-nbime.so nbimegtktest

im-nbime.so: $(OBJS)
	$(CC) -shared -o $@ $(OBJS) $(LIBS)

nbimegtktest: nbimegtktest.c
	$(CC) $(CFLAGS) -o $@ nbimegtktest.c $(LIBS) -lX11 -lXtst

$(OBJS): $(CORE)/nbcore.h $(CORE)/plist.h $(CORE)/romaji.h $(CORE)/engine.h

# The module and a cache that names it, for GTK_IM_MODULE_FILE.
immodules.cache: im-nbime.so
	$(QUERY) $(CURDIR)/im-nbime.so > $@

# The cache GTK_IM_MODULE_FILE names replaces GTK's own: it lists the
# system's modules too.
SYSMODULES = $(wildcard $(shell pkg-config --variable=libdir gtk+-3.0)/gtk-3.0/3.0.0/immodules/*.so)

install: im-nbime.so
	install -d $(GTKDIR)
	install -m 755 im-nbime.so $(GTKDIR)/
	$(QUERY) $(SYSMODULES) $(GTKDIR)/im-nbime.so > $(GTKDIR)/immodules.cache

clean:
	rm -f *.o $(CORE)/*.o im-nbime.so nbimegtktest immodules.cache
