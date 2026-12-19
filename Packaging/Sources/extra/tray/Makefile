# nextspace-tray (build-debs.sh: make -C Packaging/Sources/extra/tray)
CFLAGS ?= -O2 -g
override CFLAGS += -Wall -Wno-deprecated-declarations $(shell pkg-config --cflags gtk+-3.0 libnm libpulse-mainloop-glib json-glib-1.0)
LIBS = $(shell pkg-config --libs gtk+-3.0 libnm libpulse-mainloop-glib json-glib-1.0) -lm
OBJS = main.o network.o sound.o bluetooth.o input.o

nextspace-tray: $(OBJS)
	$(CC) $(LDFLAGS) -o $@ $(OBJS) $(LIBS)

$(OBJS): tray.h

clean:
	rm -f nextspace-tray $(OBJS)
