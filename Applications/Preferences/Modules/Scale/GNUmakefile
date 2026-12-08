# -*- mode: makefile-gmake -*-

include $(GNUSTEP_MAKEFILES)/common.make

BUNDLE_NAME = Scale
BUNDLE_EXTENSION = .preferences

$(BUNDLE_NAME)_PRINCIPAL_CLASS = ScalePrefs
$(BUNDLE_NAME)_STANDARD_INSTALL = no

$(BUNDLE_NAME)_OBJC_FILES = Scale.m
$(BUNDLE_NAME)_HEADERS = Scale.h

$(BUNDLE_NAME)_RESOURCE_FILES = \
	Resources/Scale.tiff \
	Resources/bundle.registry

$(BUNDLE_NAME)_LANGUAGES = English Japanese
$(BUNDLE_NAME)_LOCALIZED_RESOURCE_FILES = Localizable.strings

-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/bundle.make
-include GNUmakefile.postamble
