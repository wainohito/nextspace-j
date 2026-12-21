# nextspace-j-bootsplash: make; make DESTDIR=... install
CFLAGS ?= -O2 -Wall -Wextra
SHARE = /usr/share/bootsplash
UNITS = /usr/lib/systemd/system

all: bootsplash

bootsplash: bootsplash.c
	$(CC) $(CPPFLAGS) $(CFLAGS) -DSHARE='"$(SHARE)"' $(LDFLAGS) -o $@ $<

install: bootsplash
	install -D -m 755 bootsplash $(DESTDIR)/usr/sbin/bootsplash
	install -D -m 755 bootsplash-grub $(DESTDIR)/usr/sbin/bootsplash-grub
	install -D -m 755 initramfs-hook $(DESTDIR)/usr/share/initramfs-tools/hooks/nextspace-j-bootsplash
	install -d $(DESTDIR)$(SHARE)
	install -m 644 data/panel-loading.ppm data/panel-progress.ppm \
	        data/panel-testing.ppm data/panel-shutdown.ppm data/bar.txt $(DESTDIR)$(SHARE)/
	install -d $(DESTDIR)$(UNITS)
	install -m 644 systemd/bootsplash.service systemd/bootsplash-next.service \
	        systemd/bootsplash-shutdown.service $(DESTDIR)$(UNITS)/
	install -D -m 644 README.md $(DESTDIR)/usr/share/doc/nextspace-j-bootsplash/README.md

clean:
	rm -f bootsplash

.PHONY: all install clean
