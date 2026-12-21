# Qt draws with the box's graphics chip (OpenGL ES + eglfs) on boxes that have a GLES driver.
# OpenPLi does not turn on OpenGL for the whole system, so Qt is built without it by default.
# Software drawing (linuxfb) stays in as the fallback (DECISIONS.md "Graphics on the box").
# Which boxes: NONAMEOS_GPU (conf/layer.conf), the graphics chip family from OpenPLi's machine features.
QT_GLES_BOX = "${@'1' if d.getVar('NONAMEOS_GPU') else ''}"

PACKAGECONFIG:remove = "${@'no-opengl' if d.getVar('QT_GLES_BOX') else ''}"
PACKAGECONFIG:append = "${@' gles2 eglfs' if d.getVar('QT_GLES_BOX') else ''}"
DEPENDS:append = "${@' virtual/egl virtual/libgles2' if d.getVar('QT_GLES_BOX') else ''}"
# Mali family: Qt's own eglfs_mali connector. Asked for by name, so a Mali library Qt cannot use stops
# the build here (CMake error) instead of giving an image whose UI cannot draw.
EXTRA_OECMAKE:append = "${@' -DFEATURE_eglfs_mali=ON' if d.getVar('NONAMEOS_GPU') == 'mali' else ''}"
# Zgemma H9SE, Novaler Multibox SE and 4K Pro: Mesa's files say the driver has GBM, but the library itself has none of its functions
EXTRA_OECMAKE:append:h9se = " -DFEATURE_eglfs_gbm=OFF"
EXTRA_OECMAKE:append:multiboxse = " -DFEATURE_eglfs_gbm=OFF"
EXTRA_OECMAKE:append:multiboxpro = " -DFEATURE_eglfs_gbm=OFF"
# Built against one box's driver, so the package belongs to that box
PACKAGE_ARCH = "${@'${MACHINE_ARCH}' if d.getVar('QT_GLES_BOX') else '${TUNE_PKGARCH}'}"
# Qt's graphics libraries link the box's GLES driver (libv3ddriver.so on Vu+): install it with Qt
QT_GLES_DRIVER = "${@d.getVar('PREFERRED_PROVIDER_virtual/egl') if d.getVar('QT_GLES_BOX') else ''}"
RDEPENDS:${PN}:append = " ${QT_GLES_DRIVER}"
RDEPENDS:${PN}-plugins:append = " ${QT_GLES_DRIVER}"
