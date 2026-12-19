# NBInputMethod for Qt: the platform input context plugin, built against
# Qt 5 and Qt 6 (qt5/ and qt6/), and its test, nbimeqttest (Qt 6) and
# nbimeqt5test.
#   gmake; gmake install PREFIX=/usr/lib/nbime
# The plugins go to $(PREFIX)/lib/qtN/platforminputcontexts: name that
# directory's parent in QT_PLUGIN_PATH, or install with QT5DIR / QT6DIR
# set to the system's (`qtpaths -query QT_INSTALL_PLUGINS`).
PREFIX ?= /usr/lib/nbime
CORE = ../core
CC = cc
CXX = c++
PLUGIN = libnbimeplatforminputcontextplugin.so

# The Qt private headers (qpa) live under the version.
qtflags = $(shell pkg-config --cflags $(1)Gui) \
  -I$(shell pkg-config --variable=includedir $(1)Core)/QtCore/$(shell pkg-config --modversion $(1)Core) \
  -I$(shell pkg-config --variable=includedir $(1)Core)/QtGui/$(shell pkg-config --modversion $(1)Gui) \
  -I$(shell pkg-config --variable=includedir $(1)Core)/QtGui/$(shell pkg-config --modversion $(1)Gui)/QtGui
QT5FLAGS = $(call qtflags,Qt5)
QT6FLAGS = $(call qtflags,Qt6)
MOC5 = $(firstword $(wildcard /usr/lib/qt5/bin/moc /usr/lib/*/qt5/bin/moc) moc)
MOC6 = $(firstword $(wildcard /usr/lib/qt6/libexec/moc /usr/lib/*/qt6/libexec/moc) moc)
QT5DIR ?= $(PREFIX)/lib/qt5/platforminputcontexts
QT6DIR ?= $(PREFIX)/lib/qt6/platforminputcontexts

CFLAGS += -O2 -g -Wall -fPIC $(shell pkg-config --cflags glib-2.0)
CXXFLAGS += -O2 -g -Wall -fPIC -std=c++17 -I$(CORE) $(shell pkg-config --cflags glib-2.0)
GLIB = $(shell pkg-config --libs glib-2.0)
CORE_OBJS = obj/nbcore.o obj/plist.o obj/romaji.o obj/engine.o

all: qt5/$(PLUGIN) qt6/$(PLUGIN) nbimeqttest nbimeqt5test

obj/%.o: $(CORE)/%.c $(wildcard $(CORE)/*.h)
	@mkdir -p obj
	$(CC) $(CFLAGS) -c -o $@ $<

obj/qt6/nbime-qt.moc: nbime-qt.cpp
	@mkdir -p obj/qt6
	$(MOC6) $(filter -I% -D%,$(QT6FLAGS)) -o $@ $<
obj/qt5/nbime-qt.moc: nbime-qt.cpp
	@mkdir -p obj/qt5
	$(MOC5) $(filter -I% -D%,$(QT5FLAGS)) -o $@ $<

obj/qt6.o: nbime-qt.cpp nbime.json obj/qt6/nbime-qt.moc $(CORE)/nbcore.h
	$(CXX) $(CXXFLAGS) -Iobj/qt6 $(QT6FLAGS) -c -o $@ $<
obj/qt5.o: nbime-qt.cpp nbime.json obj/qt5/nbime-qt.moc $(CORE)/nbcore.h
	$(CXX) $(CXXFLAGS) -Iobj/qt5 $(QT5FLAGS) -c -o $@ $<

qt6/$(PLUGIN): obj/qt6.o $(CORE_OBJS)
	@mkdir -p qt6
	$(CXX) -shared -o $@ $^ $(shell pkg-config --libs Qt6Gui) $(GLIB)
qt5/$(PLUGIN): obj/qt5.o $(CORE_OBJS)
	@mkdir -p qt5
	$(CXX) -shared -o $@ $^ $(shell pkg-config --libs Qt5Gui) $(GLIB)

nbimeqttest: nbimeqttest.cpp
	$(CXX) $(CXXFLAGS) $(shell pkg-config --cflags Qt6Widgets) -o $@ $< \
	  $(shell pkg-config --libs Qt6Widgets) -lX11 -lXtst
nbimeqt5test: nbimeqttest.cpp
	$(CXX) $(CXXFLAGS) $(shell pkg-config --cflags Qt5Widgets) -o $@ $< \
	  $(shell pkg-config --libs Qt5Widgets) -lX11 -lXtst

install: qt5/$(PLUGIN) qt6/$(PLUGIN)
	install -d $(DESTDIR)$(QT5DIR) $(DESTDIR)$(QT6DIR)
	install -m 644 qt5/$(PLUGIN) $(DESTDIR)$(QT5DIR)/
	install -m 644 qt6/$(PLUGIN) $(DESTDIR)$(QT6DIR)/

clean:
	rm -rf obj qt5 qt6 nbimeqttest nbimeqt5test
