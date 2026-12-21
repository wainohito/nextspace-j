#!/bin/sh

. ../environment.sh
. /Developer/Makefiles/GNUstep.sh
. /etc/profile.d/nextspace.sh

#----------------------------------------
# Install package dependecies
#----------------------------------------
${ECHO} ">>> Installing ${OS_ID} packages for GNUstep Base (Foundation) build"
if [ ${OS_ID} = "debian" ] || [ ${OS_ID} = "ubuntu" ]; then
	${ECHO} "Debian-based Linux distribution: calling 'apt-get install'."
	sudo apt-get install -y ${GNUSTEP_BASE_DEPS} || exit 1
else
	${ECHO} "RedHat-based Linux distribution: calling 'yum -y install'."
	SPEC_FILE=${PROJECT_DIR}/Packaging/RedHat/SPECS/nextspace-gnustep.spec
	DEPS=`rpmspec -q --buildrequires ${SPEC_FILE} | grep -v libobjc2 | awk -c '{print $1}'`
	sudo yum -y install ${DEPS} || exit 1
fi

#----------------------------------------
# Download
#----------------------------------------
GIT_PKG_NAME=libs-base-base-${gnustep_base_version}

# The source tree is patched once, when extracted.  A tree extracted by an
# earlier build lacks the patches added or changed since: extract it again
# when this script or the patches have changed.
BASE_PATCHES=${PROJECT_DIR}/Libraries/gnustep
BASE_STAMP=$(cat $0 ${BASE_PATCHES}/libs-base_*.patch | sha256sum | cut -d" " -f1)
if [ -d ${BUILD_ROOT}/${GIT_PKG_NAME} ] &&
   [ "$(cat ${BUILD_ROOT}/${GIT_PKG_NAME}/.nextspace-j-patches 2>/dev/null)" != "$BASE_STAMP" ]; then
	echo "libs-base: the patches have changed; extracting the sources again"
	rm -rf ${BUILD_ROOT}/${GIT_PKG_NAME}
fi
if [ ! -d ${BUILD_ROOT}/${GIT_PKG_NAME} ]; then
	[ -s ${BUILD_ROOT}/${GIT_PKG_NAME}.tar.gz ] ||
	curl -L https://github.com/gnustep/libs-base/archive/base-${gnustep_base_version}.tar.gz -o ${BUILD_ROOT}/${GIT_PKG_NAME}.tar.gz
	cd ${BUILD_ROOT}
	tar zxf ${GIT_PKG_NAME}.tar.gz || exit 1
	cd ${GIT_PKG_NAME}
	# NEXTSPACE-J: Distributed Objects and gdomap on the loopback address only
	patch -p1 < ${BASE_PATCHES}/libs-base_LocalOnly.patch || exit 1
	# NEXTSPACE-J: no iconv //TRANSLIT probe of every encoding at start
	patch -p1 < ${BASE_PATCHES}/libs-base_LazyTranslit.patch || exit 1
	echo "$BASE_STAMP" > .nextspace-j-patches
	cd ../..
fi

#----------------------------------------
# Build
#----------------------------------------
cd ${BUILD_ROOT}/${GIT_PKG_NAME} || exit 1
if [ -d obj ]; then
	$MAKE_CMD clean
fi
./configure || exit 1
$MAKE_CMD || exit 1

#----------------------------------------
# Install
#----------------------------------------
$INSTALL_CMD
cd ${_PWD}

#----------------------------------------
# Install services
#----------------------------------------
SOURCES_DIR=${PROJECT_DIR}/Libraries/gnustep

$MKDIR_CMD $DEST_DIR/usr/NextSpace/etc
$CP_CMD ${SOURCES_DIR}/gdomap.interfaces $DEST_DIR/usr/NextSpace/etc/
$MKDIR_CMD $DEST_DIR/usr/NextSpace/lib/systemd
$CP_CMD ${SOURCES_DIR}/gdomap.service $DEST_DIR/usr/NextSpace/lib/systemd
$CP_CMD ${SOURCES_DIR}/gdnc.service $DEST_DIR/usr/NextSpace/lib/systemd
$CP_CMD ${SOURCES_DIR}/gdnc-local.service $DEST_DIR/usr/NextSpace/lib/systemd

if [ "$DEST_DIR" = "" ] && [ "$GITHUB_ACTIONS" != "true" ]; then
	sudo ldconfig
	sudo systemctl daemon-reload
	systemctl status gdomap || sudo systemctl enable /usr/NextSpace/lib/systemd/gdomap.service;
	systemctl status gdnc || sudo systemctl enable /usr/NextSpace/lib/systemd/gdnc.service;
	sudo systemctl enable /usr/NextSpace/lib/systemd/gdnc-local.service;
	sudo systemctl start gdomap gdnc
fi
