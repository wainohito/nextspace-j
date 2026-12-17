AC_INIT([wmmisc], [1.2], [wmaker-dev@googlegroups.com])
AM_INIT_AUTOMAKE([foreign subdir-objects])
AC_CONFIG_SRCDIR([configure.ac])
AC_PROG_CC
AC_SEARCH_LIBS([nearbyintf], [m], [], [
  AC_MSG_ERROR([unable to find the nearbyintf() function])
])
PKG_CHECK_MODULES([DOCKAPP], [dockapp])
dnl NEXTSPACE-J: the users are counted by systemd-logind when there is
dnl libsystemd (Debian 13 has no utmp any more)
PKG_CHECK_MODULES([SYSTEMD], [libsystemd],
  [AC_DEFINE([HAVE_LIBSYSTEMD], [1], [Count the users with systemd-logind])],
  [AC_MSG_WARN([no libsystemd: the users are counted in utmp])])
AC_CONFIG_FILES([Makefile])
AC_OUTPUT
