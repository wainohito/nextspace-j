include $(GNUSTEP_MAKEFILES)/common.make

BUNDLE_NAME = NBInputMethod
BUNDLE_EXTENSION = .bundle
BUNDLE_INSTALL_DIR = $(GNUSTEP_USER_LIBRARY)/Bundles

NBInputMethod_OBJC_FILES = \
	NBIMLoader.m \
	NBInputManager.m \
	NBRomaji.m \
	NBEngineClient.m \
	NBCandidatePanel.m \
	NBLearning.m \
	Shared.m

NBInputMethod_PRINCIPAL_CLASS = NBIMLoader
NBInputMethod_BUNDLE_LIBS = -lgnustep-gui -lgnustep-base -lX11

ADDITIONAL_OBJCFLAGS += -I../shared -fobjc-arc -Wall -Wno-unused-function

include $(GNUSTEP_MAKEFILES)/bundle.make
