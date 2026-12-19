include $(GNUSTEP_MAKEFILES)/common.make

GNUSTEP_INSTALLATION_DOMAIN = LOCAL

APP_NAME = Facets
Facets_APPLICATION_ICON = Facets.tiff
Facets_PRINCIPAL_CLASS = NSApplication

Facets_OBJC_FILES = \
	FCApp.m \
	FCDocument.m \
	FCWorksheetView.m \
	MXModel.m \
	MXFormula.m \
	MXSeries.m \
	FCChart.m

Facets_HEADER_FILES = FCDocument.h FCWorksheetView.h MXModel.h MXFormula.h MXSeries.h FCChart.h

Facets_RESOURCE_FILES = Facets.tiff FacetsDoc.tiff Examples
Facets_LANGUAGES = English Japanese
Facets_LOCALIZED_RESOURCE_FILES = Localizable.strings

ADDITIONAL_OBJCFLAGS = -fobjc-arc -Wall -Wno-import

include $(GNUSTEP_MAKEFILES)/application.make

# the engine's tests (no window): make test
TOOL_FLAGS = -fobjc-arc `gnustep-config --objc-flags`
TOOL_LIBS = `gnustep-config --base-libs`

test: MXModel.m MXFormula.m mxtest.m MXSeries.m seriestest.m
	mkdir -p obj
	$(CC) $(TOOL_FLAGS) mxtest.m MXModel.m MXFormula.m -o obj/mxtest $(TOOL_LIBS)
	./obj/mxtest
	$(CC) $(TOOL_FLAGS) seriestest.m MXSeries.m -o obj/seriestest $(TOOL_LIBS)
	./obj/seriestest

# the example worksheet: make example
example: MXModel.m MXFormula.m mkexample.m
	mkdir -p obj Examples
	$(CC) $(TOOL_FLAGS) mkexample.m MXModel.m MXFormula.m -o obj/mkexample $(TOOL_LIBS)
	./obj/mkexample Examples/売上計画.facets

# the icons (Facets.tiff, FacetsDoc.tiff), drawn in the manner of the
# NeXTSpirit icons with Mail's helpers (Graphics/NeXTSpirit/README.md)
icons:
	python3 Icons/make-facets-icons.py .
