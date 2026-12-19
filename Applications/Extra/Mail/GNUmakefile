include $(GNUSTEP_MAKEFILES)/common.make

GNUSTEP_INSTALLATION_DOMAIN = LOCAL

APP_NAME = Mail
Mail_APPLICATION_ICON = Mail.tiff
Mail_PRINCIPAL_CLASS = NSApplication

Mail_OBJC_FILES = \
	MLApp.m \
	MLMailboxController.m \
	MLComposeController.m \
	MLPreferences.m \
	MLToolButton.m \
	MLAccount.m \
	MLIMAP.m \
	MLOutgoing.m \
	MLMessage.m \
	MLDKIM.m \
	MLHTML.m \
	MLHTMLView.m \
	MLSafety.m

Mail_HEADER_FILES = MLMailboxController.h MLComposeController.h MLPreferences.h \
	MLToolButton.h MLAccount.h MLIMAP.h MLOutgoing.h MLMessage.h MLDKIM.h MLHTML.h MLHTMLView.h MLSafety.h

Mail_RESOURCE_FILES = Mail.tiff $(wildcard Images/*.tiff)
Mail_LANGUAGES = English Japanese
Mail_LOCALIZED_RESOURCE_FILES = Localizable.strings

ADDITIONAL_OBJCFLAGS = -fobjc-arc -Wall -Wno-import `pkg-config --cflags libxml-2.0`
ADDITIONAL_GUI_LIBS = -lPantomime `pkg-config --libs libxml-2.0 libcrypto` -lresolv

include $(GNUSTEP_MAKEFILES)/application.make

# the tests (no server needed): make test
TOOL_FLAGS = -fobjc-arc `gnustep-config --objc-flags` `pkg-config --cflags libxml-2.0`
TOOL_LIBS = `gnustep-config --gui-libs` -lPantomime `pkg-config --libs libxml-2.0 libcrypto` -lresolv
CORE = MLMessage.m MLHTML.m MLDKIM.m MLSafety.m

test: $(CORE) Tests/coretest.m Tests/dkimtest.m
	mkdir -p obj
	$(CC) $(TOOL_FLAGS) -I. Tests/coretest.m $(CORE) -o obj/coretest $(TOOL_LIBS)
	$(CC) $(TOOL_FLAGS) -I. Tests/dkimtest.m MLDKIM.m -o obj/dkimtest $(TOOL_LIBS)

# against test servers (Tests/README): make nettest
nettest: Tests/nettest.m MLAccount.m MLIMAP.m MLOutgoing.m MLMessage.m
	mkdir -p obj
	$(CC) $(TOOL_FLAGS) -I. Tests/nettest.m MLAccount.m MLIMAP.m MLOutgoing.m MLMessage.m -o obj/nettest $(TOOL_LIBS)

# the icons (Mail.tiff, Images/*.tiff) from the NeXTSpirit PNGs
# (Graphics/NeXTSpirit/README.md): make icons PNG=<dir>
icons:
	python3 Icons/make-mail-icons.py $(PNG) .
