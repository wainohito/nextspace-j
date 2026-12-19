# -*- mode: makefile-gmake -*-
# NEXTSPACE-J: the Japanese Input module of Preferences (NBInputMethod's
# settings), installed by nextspace-j-input.

include $(GNUSTEP_MAKEFILES)/common.make

BUNDLE_NAME = JapaneseInput
BUNDLE_EXTENSION = .preferences

$(BUNDLE_NAME)_PRINCIPAL_CLASS = JapaneseInputPrefs
$(BUNDLE_NAME)_STANDARD_INSTALL = no

$(BUNDLE_NAME)_OBJC_FILES = JapaneseInput.m Shared.m
$(BUNDLE_NAME)_HEADERS = JapaneseInput.h

$(BUNDLE_NAME)_RESOURCE_FILES = \
	Resources/JapaneseInput.tiff \
	Resources/bundle.registry

$(BUNDLE_NAME)_LANGUAGES = English Japanese
$(BUNDLE_NAME)_LOCALIZED_RESOURCE_FILES = Localizable.strings

# Preferences.h (the module protocol) from the Preferences sources
PREFERENCES_DIR ?= ../../../../../Applications/Preferences
ADDITIONAL_OBJCFLAGS += -I$(PREFERENCES_DIR) -I../shared -fobjc-arc -Wall

include $(GNUSTEP_MAKEFILES)/bundle.make
