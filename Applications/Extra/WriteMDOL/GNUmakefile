include $(GNUSTEP_MAKEFILES)/common.make

GNUSTEP_INSTALLATION_DOMAIN = LOCAL

APP_NAME = WriteMDOL
WriteMDOL_APPLICATION_ICON = WriteMDOL.tiff
WriteMDOL_PRINCIPAL_CLASS = NSApplication

WriteMDOL_OBJC_FILES = \
	WDApp.m \
	WDDocument.m \
	WDLayout.m \
	WDRuler.m \
	WDColumns.m \
	WDBlocks.m \
	WDOutline.m \
	WDTablePanel.m \
	WDText.m \
	WDPageView.m \
	WDStyler.m \
	WDMarkdown.m

WriteMDOL_HEADER_FILES = WDDocument.h WDText.h WDRuler.h WDColumns.h WDBlocks.h WDOutline.h WDTablePanel.h WDPageView.h WDStyler.h WDMarkdown.h

WriteMDOL_RESOURCE_FILES = WriteMDOL.tiff WriteMDOLDoc.tiff Examples
WriteMDOL_LANGUAGES = English Japanese
WriteMDOL_LOCALIZED_RESOURCE_FILES = Localizable.strings

ADDITIONAL_OBJCFLAGS = -fobjc-arc -Wall -Wno-import

include $(GNUSTEP_MAKEFILES)/application.make

# the tests of the Markdown reader and writer (no window): make test
TOOL_FLAGS = -fobjc-arc `gnustep-config --objc-flags`
TOOL_LIBS = `gnustep-config --base-libs`

test: WDMarkdown.m wdtest.m
	mkdir -p obj
	$(CC) $(TOOL_FLAGS) wdtest.m WDMarkdown.m -o obj/wdtest $(TOOL_LIBS)
	./obj/wdtest

# the tests of the document (they need a display): make guitest
GUITEST = wdguitest.m WDDocument.m WDLayout.m WDRuler.m WDColumns.m WDBlocks.m WDOutline.m WDTablePanel.m WDText.m WDPageView.m WDStyler.m WDMarkdown.m
guitest: $(GUITEST)
	mkdir -p obj
	$(CC) $(TOOL_FLAGS) $(GUITEST) -o obj/wdguitest `gnustep-config --gui-libs`
	./obj/wdguitest -GSX11HandlesWindowDecorations NO

# the icons, drawn in the manner of the NeXTSpirit icons with Mail's helpers
icons:
	python3 Icons/make-writemdol-icons.py .
