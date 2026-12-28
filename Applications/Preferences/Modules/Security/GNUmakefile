# -*- mode: makefile-gmake -*-

include $(GNUSTEP_MAKEFILES)/common.make

BUNDLE_NAME = Security
BUNDLE_EXTENSION = .preferences

$(BUNDLE_NAME)_PRINCIPAL_CLASS = Security
$(BUNDLE_NAME)_STANDARD_INSTALL = no

$(BUNDLE_NAME)_OBJC_FILES= \
	Security.m

$(BUNDLE_NAME)_HEADERS= \
	Security.h

$(BUNDLE_NAME)_RESOURCE_FILES = \
	Resources/Security.tiff \
	Resources/bundle.registry

$(BUNDLE_NAME)_LANGUAGES = \
	English Japanese
$(BUNDLE_NAME)_LOCALIZED_RESOURCE_FILES= Localizable.strings

-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/bundle.make
-include GNUmakefile.postamble
