# TubeView: search YouTube and play videos with mpv (VA-API) in its window
include $(GNUSTEP_MAKEFILES)/common.make

VERSION = 0.2
PACKAGE_NAME = TubeView
APP_NAME = TubeView
TubeView_APPLICATION_ICON = TubeView.tiff
TubeView_OBJC_FILES = main.m AppController.m VideoView.m MPVClient.m
TubeView_HEADER_FILES = AppController.h VideoView.h MPVClient.h
TubeView_RESOURCE_FILES = Resources/TubeView.tiff
TubeView_LOCALIZED_RESOURCE_FILES = Localizable.strings
TubeView_LANGUAGES = English Japanese
ADDITIONAL_OBJCFLAGS += -Wall
ADDITIONAL_GUI_LIBS += -lX11

include $(GNUSTEP_MAKEFILES)/application.make
