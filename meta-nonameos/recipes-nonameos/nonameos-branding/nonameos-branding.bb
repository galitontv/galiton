SUMMARY = "Galiton branding: product name and logo"
DESCRIPTION = "The single branding file, for parts of the system outside the UI program (the bridge reads the name from it)."
# The two Readex Pro fonts of the "could not start" screen are SIL OFL 1.1 (startfail/OFL.txt).
LICENSE = "GPL-2.0-or-later & OFL-1.1"
LIC_FILES_CHKSUM = "file://${COREBASE}/meta/files/common-licenses/GPL-2.0-or-later;md5=fed54355545ffd980b814dab4a3b312c \
                    file://${COREBASE}/meta/files/common-licenses/OFL-1.1;md5=fac3a519e5e9eb96316656e0ca4f2b90"
# 0.1.1: name Galiton (6 Dec); 0.1.2: logo picture for the start-up cover; 0.1.3: boot picture (map) as the cover's background;
# 0.1.4: ".tv" box after the name (10 Dec); 0.1.5: sourceUrl github.com/galitontv/galiton (beta 1, 12 Dec);
# 0.1.6: ".tv" box at half size (12 Dec); 0.1.7: owner's TV picture on the start-up cover and its fallback logo (13 Dec);
# 0.1.8: tested boxes, and the "could not start" screen's fonts, logo and icons (14 Dec, build/tools/make_startfail_art.py)
PV = "0.1.8"

require conf/nonameos-src.inc
inherit externalsrc allarch
EXTERNALSRC = "${NONAMEOS_SRC}/branding"

do_configure[noexec] = "1"
do_compile[noexec] = "1"

do_install() {
	install -d ${D}${datadir}/nonameos
	install -m 0644 ${S}/branding.json ${D}${datadir}/nonameos/branding.json
	install -m 0644 ${S}/galiton-logo-cover.png ${D}${datadir}/nonameos/galiton-logo-cover.png
	install -m 0644 ${S}/galiton-bootpicture-map.png ${D}${datadir}/nonameos/galiton-bootpicture-map.png
	install -d ${D}${datadir}/nonameos/startfail
	for f in ReadexPro-Regular.ttf ReadexPro-SemiBold.ttf OFL.txt logo.png warning.png info.png check.png saved.png; do
		install -m 0644 ${S}/startfail/$f ${D}${datadir}/nonameos/startfail/$f
	done
}

FILES:${PN} = "${datadir}/nonameos"
