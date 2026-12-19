#
# FlyingDocks: an InnerSpace module (NEXTSPACE-J).  The icons of the
# installed applications and Dock apps fly across the screen.
#
include $(GNUSTEP_MAKEFILES)/common.make

VERSION = 1.0
PACKAGE_NAME = FlyingDocks
BUNDLE_NAME = FlyingDocks
FlyingDocks_PRINCIPAL_CLASS = FlyingDocksView
BUNDLE_EXTENSION = .InnerSpace
FlyingDocks_LANGUAGES = English Japanese
FlyingDocks_LOCALIZED_RESOURCE_FILES = Module.strings

FlyingDocks_HEADER_FILES = FlyingDocksView.h
FlyingDocks_OBJC_FILES = FlyingDocksView.m
FlyingDocks_BUNDLE_LIBS = -lXrender -lX11

include $(GNUSTEP_MAKEFILES)/aggregate.make
include $(GNUSTEP_MAKEFILES)/bundle.make
