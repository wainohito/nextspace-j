bin_PROGRAMS = wmusic
wmusic_SOURCES = src/wmusic.c src/wmusic-digits.xpm src/wmusic-master.xpm
dist_man_MANS = wmusic.1

# NEXTSPACE-J: GIO (see configure.ac)
AM_CFLAGS = $(X11_CFLAGS) $(DOCKAPP_CFLAGS) $(PLAYERCTL_CFLAGS) $(GIO_CFLAGS)
LIBS += $(X11_LIBS) $(DOCKAPP_LIBS) $(PLAYERCTL_LIBS) $(GIO_LIBS)

desktopdir = @datadir@/applications
dist_desktop_DATA = wmusic.desktop
