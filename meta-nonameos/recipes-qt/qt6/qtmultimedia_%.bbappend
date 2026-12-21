# Box EGL headers older than Qt 6.12 expects (Vu+'s, GigaBlue's 2018 Mali headers): add the missing
# standard constants. Each one only if the box's own header lacks it (files/egl-missing-ext.h).
# Every box with a known graphics family (NONAMEOS_GPU, conf/layer.conf).
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
EGL_FIX = "${@'1' if d.getVar('NONAMEOS_GPU') else ''}"
EGL_FIX_INCLUDE = "-include ${WORKDIR}/egl-missing-ext.h"
SRC_URI:append = "${@' file://egl-missing-ext.h' if d.getVar('EGL_FIX') else ''}"
CXXFLAGS:append = "${@' ' + d.getVar('EGL_FIX_INCLUDE') if d.getVar('EGL_FIX') else ''}"
# Linked against the box's GLES driver (libv3ddriver.so on Vu+, libMali.so on GigaBlue): install it
# too, and the package belongs to that box like Qt itself (qtbase_%.bbappend)
GLES_DRIVER = "${@d.getVar('PREFERRED_PROVIDER_virtual/egl') if d.getVar('EGL_FIX') else ''}"
RDEPENDS:${PN}:append = " ${GLES_DRIVER}"
RDEPENDS:${PN}-plugins:append = " ${GLES_DRIVER}"
PACKAGE_ARCH = "${@'${MACHINE_ARCH}' if d.getVar('EGL_FIX') else '${TUNE_PKGARCH}'}"
