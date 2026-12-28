# TempMon: all temperature sensors in a window (see README.md)
include $(GNUSTEP_MAKEFILES)/common.make

GNUSTEP_INSTALLATION_DOMAIN = LOCAL
VERSION = 0.1
PACKAGE_NAME = TempMon
APP_NAME = TempMon
TempMon_APPLICATION_ICON = TempMon.tiff
TempMon_PRINCIPAL_CLASS = NSApplication
TempMon_OBJC_FILES = main.m AppController.m TempView.m
TempMon_C_FILES = sensors.c
TempMon_HEADER_FILES = AppController.h TempView.h sensors.h
TempMon_RESOURCE_FILES = TempMon.tiff
TempMon_LANGUAGES = English Japanese
TempMon_LOCALIZED_RESOURCE_FILES = Localizable.strings
ADDITIONAL_OBJCFLAGS = -fobjc-arc -Wall -Wno-import
ADDITIONAL_CFLAGS = -Wall

include $(GNUSTEP_MAKEFILES)/application.make
