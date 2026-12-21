SUMMARY = "Galiton: Qt 6 graphics connector for Broadcom-family boxes (Vu+ driver first)"
DESCRIPTION = "eglfs device integration: Qt draws with the box's graphics chip on its own layer above the video. \
Ported to Qt 6 from OpenPLi's Qt 5 eglfs_libvupl patch."
# Based on Qt's eglfs device integration template (The Qt Company, LGPL-3.0) and OpenPLi's patch
LICENSE = "LGPL-3.0-only"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/LGPL-3.0-only;md5=bfccfe952269fff2b407dd11f2f3083b"
PV = "0.1.5"

SRC_URI = "file://eglfs-broadcom"
S = "${WORKDIR}/eglfs-broadcom"

inherit qt6-cmake

DEPENDS = "qtbase libvupl virtual/egl virtual/libgles2"
RDEPENDS:${PN} = "libvupl"

# Built against one box's driver, so the package belongs to that box
PACKAGE_ARCH = "${MACHINE_ARCH}"
FILES:${PN} = "${libdir}/plugins/egldeviceintegrations/*.so"
# libvupl and libnxpl come from Vu+'s closed driver packages, without version links
INSANE_SKIP:${PN} += "file-rdeps"

# Only boxes with the Vu+ graphics driver for now; other Broadcom boxes come when we test them
python () {
    if not bb.utils.contains('MACHINE_FEATURES', 'vu-eglfs', True, False, d):
        raise bb.parse.SkipRecipe("needs the Vu+ graphics driver (MACHINE_FEATURES vu-eglfs)")
}
