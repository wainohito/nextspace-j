include $(GNUSTEP_MAKEFILES)/common.make

GNUSTEP_INSTALLATION_DOMAIN = LOCAL

APP_NAME = Kartei
Kartei_APPLICATION_ICON = Kartei.tiff
Kartei_PRINCIPAL_CLASS = NSApplication

Kartei_OBJC_FILES = \
	KTApp.m \
	KTDocument.m \
	KTCardView.m \
	KTModel.m

Kartei_HEADER_FILES = KTDocument.h KTCardView.h KTModel.h

Kartei_RESOURCE_FILES = Kartei.tiff KarteiDoc.tiff Examples
Kartei_LANGUAGES = English Japanese
Kartei_LOCALIZED_RESOURCE_FILES = Localizable.strings

ADDITIONAL_OBJCFLAGS = -fobjc-arc -Wall -Wno-import

include $(GNUSTEP_MAKEFILES)/application.make

# the model's tests (no window): make test
TOOL_FLAGS = -fobjc-arc `gnustep-config --objc-flags`
TOOL_LIBS = `gnustep-config --base-libs`

test: KTModel.m kttest.m
	mkdir -p obj
	$(CC) $(TOOL_FLAGS) kttest.m KTModel.m -o obj/kttest $(TOOL_LIBS)
	./obj/kttest

# the example file: make example
example: KTModel.m mkexample.m
	mkdir -p obj Examples
	$(CC) $(TOOL_FLAGS) mkexample.m KTModel.m -o obj/mkexample $(TOOL_LIBS)
	./obj/mkexample Examples/住所録.kartei
