SUMMARY = "Galiton UI: the Qt 6 / QML TV interface"
LICENSE = "GPL-2.0-or-later"
LIC_FILES_CHKSUM = "file://${COREBASE}/meta/files/common-licenses/GPL-2.0-or-later;md5=fed54355545ffd980b814dab4a3b312c"
PV = "0.1.2"
PR = "r183"

require conf/nonameos-src.inc
inherit externalsrc qt6-cmake python3native
EXTERNALSRC = "${NONAMEOS_SRC}/ui"
# The UI's CMakeLists.txt reads ../branding/branding.json
EXTERNALSRC_BUILD = "${WORKDIR}/build"
# About and the log show "0.1.2-r49", the same as the box's package list
EXTRA_OECMAKE += "-DNONAMEOS_REVISION=${PR}"
# Software update shown only in the owner's test images (layer.conf). SECURITY-CRITICAL: human review.
EXTRA_OECMAKE += "-DNONAMEOS_SOFTWARE_UPDATE=${@'ON' if d.getVar('NONAMEOS_SOFTWARE_UPDATE') == '1' else 'OFF'}"
# Test screens from a folder only in the owner's test packages (layer.conf). SECURITY-CRITICAL: human review.
EXTRA_OECMAKE += "-DNONAMEOS_TEST_SCREENS=${@'ON' if d.getVar('NONAMEOS_TEST_SCREENS') == '1' else 'OFF'}"

DEPENDS = "qtbase qtdeclarative qtdeclarative-native qtmultimedia qtshadertools-native qttools-native"
RDEPENDS:${PN} = "nonameos-branding qtdeclarative-qmlplugins qtmultimedia-plugins qtbase-plugins gstreamer1.0-plugins-base-volume"

# Not started at boot yet: that comes with stage 6 (eglfs over Enigma2).

FILES:${PN} += "${datadir}/nonameos/*.qmap"

# Test start on the box (nonameos-try: picks the graphics family and the remote's key table)
# Remote key tables (docs/DECISIONS.md "More box models"): remote.qmap (shared, standard Linux codes)
# and one per brand with that brand's quirks (files/remote/<brand>.keys). Add a brand there only.
NONAMEOS_REMOTE_BRANDS = "vuplus gigablue"
SRC_URI = "file://nonameos-try file://make-qmap.py ${@' '.join('file://remote/%s.keys' % b for b in d.getVar('NONAMEOS_REMOTE_BRANDS').split())}"
do_install:append() {
	install -m 0755 ${WORKDIR}/nonameos-try ${D}${bindir}/nonameos-try
	install -d ${D}${datadir}/nonameos
	keys=""
	for b in ${NONAMEOS_REMOTE_BRANDS}; do keys="$keys ${WORKDIR}/remote/$b.keys"; done
	${PYTHON} ${WORKDIR}/make-qmap.py ${D}${datadir}/nonameos $keys
}
