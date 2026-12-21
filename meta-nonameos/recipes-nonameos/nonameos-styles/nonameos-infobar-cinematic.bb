SUMMARY = "Cinematic: Galiton infobar style"
DESCRIPTION = "Cinematic: Galiton infobar style (information over a black fade, tuner and signal meters)"
# Style package for the store (docs/DECISIONS.md "Styles shipped separately in the store", "Store infobar
# banners and details page": Cinematic left the image on 4 Dec). Not in the image: installed from our signed
# feed by the bridge (store.py) and read by the UI's Styles registry from /usr/share/nonameos/styles/infobar/cinematic.
LICENSE = "GPL-2.0-or-later"
LIC_FILES_CHKSUM = "file://${COREBASE}/meta/files/common-licenses/GPL-2.0-or-later;md5=fed54355545ffd980b814dab4a3b312c"
PV = "1.0.2"
PR = "r0"

require conf/nonameos-src.inc
inherit externalsrc allarch
EXTERNALSRC = "${NONAMEOS_SRC}/ui/styles/infobar/cinematic"

do_configure[noexec] = "1"
do_compile[noexec] = "1"

STYLEDIR = "${datadir}/nonameos/styles/infobar/cinematic"

# Root-owned, not writable by others: the UI refuses anything else (SafeFile::check)
do_install() {
	install -d -m 0755 ${D}${STYLEDIR}
	install -m 0644 ${S}/manifest.json ${S}/CinematicInfobar.qml ${D}${STYLEDIR}/
}

FILES:${PN} = "${STYLEDIR}"
