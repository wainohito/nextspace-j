# Debian 12 (bookworm), i386 and amd64.  Ubuntu 22.04 has its own
# ubuntu-22.deps.sh.

BUILD_TOOLS="
    curl
    clang
    cmake
    git
    make
    patch
    file
    pkg-config
    binutils
"
#--- libdispatch, libcorefoundation, libobjc2
RUNTIME_DEPS="
    libbsd-dev
    uuid-dev
    libcurl4-gnutls-dev
    libavahi-compat-libdnssd-dev
"
#--- gnustep-make
GNUSTEP_MAKE_DEPS="
    zsh
    plymouth
    plymouth-label
"
RUNTIME_RUN_DEPS="
    libbsd0
    libuuid1
    libcurl4
    libcurl3-gnutls
    libavahi-compat-libdnssd1
    zsh
    plymouth
    plymouth-label
"
#--- libwraster
WRASTER_DEPS="
    libgif-dev
    libjpeg-dev
    libpng-dev
    libtiff-dev
    libwebp-dev
    libxpm-dev
    libxmu-dev
    libxext-dev
    libx11-dev
"
WRASTER_RUN_DEPS="
    libgif7
    libjpeg62-turbo
    libtiff6
    libpng16-16
    libwebp7
    libxpm4
    libxmu6
    libxext6
    libx11-6 
"
#--- gnustep-base
GNUSTEP_BASE_DEPS="
    libffi-dev
    libxml2-dev
    libxslt1-dev
    libavahi-client-dev
    libcups2-dev
    libgnutls28-dev
"
GNUSTEP_BASE_RUN_DEPS="
    libffi8
    libavahi-client3
    libxml2
    libxslt1.1
    libicu72
    libicu-dev
    libgnutls30
    libcups2
"
#--- gnustep-gui
GNUSTEP_GUI_DEPS="
    libao-dev
    libsndfile1-dev
"
GNUSTEP_GUI_RUN_DEPS="
    libao4
    libsndfile1
"
#--- back-art
BACK_ART_DEPS="
    libart-2.0-dev
    libfreetype-dev
    libxcursor-dev
    libxfixes-dev
    libxt-dev
    libxrandr-dev
"
BACK_ART_RUN_DEPS="
    libart-2.0-2
    libfreetype6
    libxcursor1
    libxfixes3
    libxt6
    libxrandr2
"
#--- Frameworks
FRAMEWORKS_BUILD_DEPS="
    libmagic-dev
    libudisks2-dev
    libdbus-1-dev
    libupower-glib-dev
    libxkbfile-dev
    libxcursor-dev
    libxrandr-dev
    libpulse-dev
"
FRAMEWORKS_RUN_DEPS="
    libmagic1
    libglib2.0-0
    dbus
    libdbus-1-3
    udisks2
    libudisks2-0
    libupower-glib3
    libxkbfile1
    libxrandr2
    pulseaudio
    libpulse0
    upower
"
#--- Applications
APPS_BUILD_DEPS="
    libfontconfig-dev
    libxft-dev
    libxinerama-dev
    libxcomposite-dev
    libxrender-dev
    libxdamage-dev
    libexif-dev
    libpam0g-dev
"
APPS_RUN_DEPS="
    dosfstools
    exfatprogs
    e2fsprogs
    libglib2.0-bin
    fontconfig
    libfontconfig1
    libxft2
    libxinerama1
    libxcomposite1
    libxrender1
    libxdamage1
    libexif12
    xserver-xorg-core
    xserver-xorg-input-evdev
    xserver-xorg-input-synaptics
    xfonts-100dpi
    xfonts-base
    xfonts-mplus
    xserver-xorg-video-vmware
    xserver-xorg-video-intel
    x11-xkb-utils
    x11-xserver-utils
    unzip
    zip
    lhasa
"
#    libpam0g 
#xserver-xorg-input-kbd
#xserver-xorg-input-mouse

#--- japanese branch additions (used by Packaging/Debian12_x86/install.sh)
# Japanese environment: fonts and fcitx5 + Mozc input method
JAPANESE_DEPS="
    task-japanese
    fonts-noto-cjk
    fonts-noto-cjk-extra
    fonts-vlgothic
    fcitx5
    fcitx5-mozc
    fcitx5-frontend-gtk2
    fcitx5-frontend-gtk3
    fcitx5-frontend-gtk4
    fcitx5-frontend-qt5
    fcitx5-frontend-qt6
    fcitx5-config-qt
    im-config
"
# Input mode / volume in the Dock (Window Maker dockapp + tray icons: the
# volume is nextspace-sound-output, with pulseaudio-utils)
# and the network (NetworkManager with Wi-Fi: its Recommends are not on
# the ISO, and polkitd lets the user control it), Bluetooth (BlueZ; the
# PulseAudio module for headphones and speakers)
# nextspace-tray (C: GTK 3, libnm, libpulse, json-glib)
TRAY_BUILD_DEPS="
    libgtk-3-dev
    libnm-dev
    libpulse-dev
    libjson-glib-dev
"
# the tray and Preferences' Bluetooth and sound commands (Python: Gio, GTK
# for the pairing dialogs of "nextspace-bluetooth pair")
TRAY_DEPS="
    wmsystemtray
    pulseaudio-utils
    fontconfig
    network-manager
    polkitd
    wpasupplicant
    wireless-regdb
    gir1.2-gtk-3.0
    python3-gi
    bluez
    pulseaudio-module-bluetooth
"
# Applications/Extra (gs-desktop apps, PDFKit, TerminalKit, WebBrowser)
EXTRA_APPS_BUILD_DEPS="
    libxtst-dev
    libsdl2-dev
    libvncserver-dev
    libdbus-1-dev
    libfreetype-dev
    libxss-dev
    libfontconfig-dev
"
EXTRA_APPS_RUN_DEPS="
    vlc-bin
    vlc-plugin-base
    vlc-plugin-video-output
    scrot
    slop
    ffmpeg
    sane-utils
    avahi-utils
    recollcmd
    poppler-utils
    unrtf
    rclone
    freerdp2-x11
    xdotool
    python3
    firefox-esr
    chromium
    libxss1
    fontconfig
"
# Applications/Extra/Dockapps: building the dockapps of src/ (the Debian
# dockapps themselves are listed in Applications/Extra/Dockapps/dockapps.list)
DOCKAPPS_BUILD_DEPS="
    gcc
    autoconf
    automake
    libdockapp-dev
    libasound2-dev
    libxpm-dev
    libxext-dev
    lm-sensors
    libgtk2.0-dev
    libgtk-3-dev
    libplayerctl-dev
    libcurl4-gnutls-dev
    libsystemd-dev
    libxt-dev
    pkgconf
"
