# -*- mode: makefile-gmake -*-

GNUSTEP_INSTALLATION_DOMAIN = LOCAL
include $(GNUSTEP_MAKEFILES)/common.make

#GNUSTEP_BUILD_DIR = /Users/me/Projects/==BUILD==/Preferences.build

#
# Application
#
VERSION = 0.5
PACKAGE_NAME = Preferences
APP_NAME = Preferences
$(APP_NAME)_APPLICATION_ICON = Mask.tiff

SUBPROJECTS = \
	Modules/Localization \
	Modules/Date \
	Modules/Font \
	Modules/Display \
	Modules/Scale \
	Modules/Network \
	Modules/Bluetooth \
	Modules/Screen \
	Modules/Power \
	Modules/Keyboard \
	Modules/Mouse \
	Modules/Sound \
	Modules/Services \
	Modules/Security \
	Modules/Expert
#	Modules/Menu \
#	Modules/Password

#
# Resource files
#
$(APP_NAME)_RESOURCE_FILES = \
	Modules/Localization/Localization.preferences \
	Modules/Date/Date.preferences \
	Modules/Font/Font.preferences \
	Modules/Display/Display.preferences \
	Modules/Scale/Scale.preferences \
	Modules/Network/Network.preferences \
	Modules/Bluetooth/Bluetooth.preferences \
	Modules/Screen/Screen.preferences \
	Modules/Power/Power.preferences \
	Modules/Keyboard/Keyboard.preferences \
	Modules/Mouse/Mouse.preferences \
	Modules/Sound/Sound.preferences \
	Modules/Services/Services.preferences \
	Modules/Security/Security.preferences \
	Modules/Expert/Expert.preferences
#	Modules/Menu/Menu.preferences \
#	Modules/Password/Password.preferences

#
# Localization
#
$(APP_NAME)_LANGUAGES = English Japanese
$(APP_NAME)_LOCALIZED_RESOURCE_FILES = Localizable.strings \
	Preferences.gorm \
	PrefsWindow.gorm \
	InfoPanel.gorm \
	Preferences.tiff \
	Preferences.png \
	ClockViewTile.tiff \
	WorldMap.tiff

#
# Header files
#
$(APP_NAME)_HEADER_FILES = Prefernces.h
$(APP_NAME)_HEADER_FILES_INSTALL_DIR = $(GNUSTEP_SYSTEM_HEADERS)/apps

#
# Class files
#
$(APP_NAME)_OBJC_FILES = \
AppController.m \
PrefsController.m

#
# Other sources
#
$(APP_NAME)_OBJC_FILES += \
Preferences_main.m 

#
# Makefiles
#
-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/aggregate.make
include $(GNUSTEP_MAKEFILES)/application.make
-include GNUmakefile.postamble
