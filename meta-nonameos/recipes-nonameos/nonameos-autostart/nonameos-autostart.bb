SUMMARY = "Galiton: start the TV interface at power on"
DESCRIPTION = "Waits for Enigma2 and the Galiton bridge, then starts the UI with the graphics chip, \
with limited restarts. Image only: the test feed does not carry it (docs/DECISIONS.md, Image step)."
LICENSE = "GPL-2.0-or-later"
LIC_FILES_CHKSUM = "file://${COREBASE}/meta/files/common-licenses/GPL-2.0-or-later;md5=fed54355545ffd980b814dab4a3b312c"
PV = "0.1.2"
PR = "r0"

SRC_URI = "file://nonameos-boot file://nonameos-ui.init"
S = "${WORKDIR}"

inherit update-rc.d allarch
INITSCRIPT_NAME = "nonameos-ui"
# Runlevel 3 only (Enigma2's runlevel); stopped first when the box shuts down or reboots
INITSCRIPT_PARAMS = "start 99 3 . stop 01 0 6 ."

RDEPENDS:${PN} = "nonameos-ui"

do_install() {
	install -d ${D}${bindir} ${D}${sysconfdir}/init.d
	install -m 0755 ${WORKDIR}/nonameos-boot ${D}${bindir}/nonameos-boot
	install -m 0755 ${WORKDIR}/nonameos-ui.init ${D}${sysconfdir}/init.d/nonameos-ui
}
