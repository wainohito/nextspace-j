#!/bin/sh

. ../environment.sh
. /Developer/Makefiles/GNUstep.sh
. /etc/profile.d/nextspace.sh

#----------------------------------------
# Install package dependecies
#----------------------------------------
if [ ${OS_ID} = "debian" ] || [ ${OS_ID} = "ubuntu" ]; then
  	${ECHO} ">>> Installing packages for GNUstep GUI (AppKit) build"
	sudo apt-get install -q -y ${GNUSTEP_GUI_DEPS}
fi

#----------------------------------------
# Download
#----------------------------------------
GIT_PKG_NAME=libs-gui-gui-${gnustep_gui_version}
SOURCES_DIR=${PROJECT_DIR}/Libraries/gnustep

# The source tree is patched once, when extracted.  A tree extracted by an
# earlier build lacks the patches added since: extract it again when this
# script or the patches have changed.
GUI_STAMP=$( (cat $0; find ${SOURCES_DIR} -path "${SOURCES_DIR}/libs-gui_*" -type f | LC_ALL=C sort | xargs cat) | sha256sum | cut -d" " -f1)
if [ -d ${BUILD_ROOT}/${GIT_PKG_NAME} ] &&
   [ "$(cat ${BUILD_ROOT}/${GIT_PKG_NAME}/.nextspace-j-patches 2>/dev/null)" != "$GUI_STAMP" ]; then
	echo "libs-gui: the patches have changed; extracting the sources again"
	rm -rf ${BUILD_ROOT}/${GIT_PKG_NAME}
fi
if [ ! -d ${BUILD_ROOT}/${GIT_PKG_NAME} ]; then
	[ -s ${BUILD_ROOT}/${GIT_PKG_NAME}.tar.gz ] ||
	curl -L https://github.com/gnustep/libs-gui/archive/gui-${gnustep_gui_version}.tar.gz -o ${BUILD_ROOT}/${GIT_PKG_NAME}.tar.gz
	cd ${BUILD_ROOT}
	tar zxf ${GIT_PKG_NAME}.tar.gz || exit 1
	# Patches
	cd ${BUILD_ROOT}/${GIT_PKG_NAME}
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSApplication.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSPopUpButton.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_GSThemeDrawing.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSTextView_markedText.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSImage_scale.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSWindow_miniwindow.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_GSWindowDecorationView_scale.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSWindow_savedframe.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSView_invalidRect.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSScreen_scale.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSHelpManager_HelpViewer.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSFontManager_localize.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSAlert_title.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSMenu_onscreen.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSMenu_keeptop.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_GSHorizontalTypesetter_kinsoku.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_GSToolTips_onscreen.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_PrintPanels_localize.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_surrogate_pairs.patch || exit 1
	patch -p1 < ${SOURCES_DIR}/libs-gui_NSWindow_screentop.patch || exit 1
	# Japanese localization (NextSpace fork)
	cp ${SOURCES_DIR}/libs-gui_Japanese.strings Resources/Japanese.lproj/Localizable.strings
	# Japanese panels (generated from Panels/English.lproj with
	# Localization/Japanese/make-lproj.py and libs-gui_Panels_Japanese.json)
	rm -rf Panels/Japanese.lproj
	cp -R ${SOURCES_DIR}/libs-gui_Panels_Japanese.lproj Panels/Japanese.lproj
#	cd Images
#	tar zxf ${SOURCES_DIR}/gnustep-gui-images.tar.gz
	echo "$GUI_STAMP" > .nextspace-j-patches
fi

#----------------------------------------
# Build
#----------------------------------------
cd ${BUILD_ROOT}/${GIT_PKG_NAME} || exit 1
if [ -d obj ]; then
	$MAKE_CMD clean
fi
if [ ${OS_ID} = "debian" ] || [ ${OS_ID} = "ubuntu" ]; then
	./configure --disable-icu-config || exit 1
else
	./configure || exit 1
fi
$MAKE_CMD || exit 1

#----------------------------------------
# Install
#----------------------------------------
$INSTALL_CMD || exit 1
# libwraster crashes on loading default GNUstep common_Tile.tiff.
# Replace it in case when NextSpace theme will be disabled.
print_H2 "Replacing /Library/Images/common_Tile.tiff..."
$MKDIR_CMD $DEST_DIR/Library/Images
$CP_CMD -f -v ${SOURCES_DIR}/nextspace-theme/Resources/ThemeImages/common_Tile.tiff $DEST_DIR/Library/Images || exit 1

#----------------------------------------
# Download theme
#----------------------------------------
THEME_SOURCES_DIR=${SOURCES_DIR}/nextspace-theme
BUILD_DIR=${BUILD_ROOT}/nextspace-theme

if [ -d ${BUILD_DIR} ]; then
	rm -rf ${BUILD_DIR} || exit 1
fi
cp -R ${THEME_SOURCES_DIR} ${BUILD_ROOT} || exit 1

#----------------------------------------
# Build and install theme
#----------------------------------------
cd ${BUILD_DIR} || exit 1
$MAKE_CMD || exit 1
$INSTALL_CMD || exit 1

#----------------------------------------
# Install global defaults
#----------------------------------------
print_H2 "Installing /Libraries/Preferences/GlobalDefaults.plist..."
if ! [ -d $DEST_DIR/Library/Preferences ];then
	$MKDIR_CMD -v $DEST_DIR/Library/Preferences || exit 1
fi
$CP_CMD ${SOURCES_DIR}/GlobalDefaults.plist $DEST_DIR/Library/Preferences || exit 1

#----------------------------------------
# Install services
#----------------------------------------
$MKDIR_CMD $DEST_DIR/usr/NextSpace/lib/systemd
$CP_CMD ${SOURCES_DIR}/gpbs.service $DEST_DIR/usr/NextSpace/lib/systemd || exit 1

if [ "$DEST_DIR" = "" ] && [ "$GITHUB_ACTIONS" != "true" ]; then
	sudo ldconfig
	sudo systemctl daemon-reload || exit 1
	systemctl status gpbs || sudo systemctl enable /usr/NextSpace/lib/systemd/gpbs.service;
fi
