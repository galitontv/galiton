SUMMARY = "Slate: Galiton infobar style"
DESCRIPTION = "Slate: Galiton infobar style (four cards and a reception strip)"
# Style package for the store (docs/DECISIONS.md "Styles shipped separately in the store"). Not in the
# image: installed from our signed feed by the bridge (store.py) and read by the UI's Styles registry
# from /usr/share/nonameos/styles/infobar/slate. Code and artwork GPL-2.0-or-later, dali44G (NOTICE.txt;
# CC BY-NC-SA 4.0 until 1.0.0, relicensed by the author 11 Dec).
LICENSE = "GPL-2.0-or-later"
LIC_FILES_CHKSUM = "file://${COREBASE}/meta/files/common-licenses/GPL-2.0-or-later;md5=fed54355545ffd980b814dab4a3b312c"
PV = "1.0.3"
PR = "r0"

require conf/nonameos-src.inc
inherit externalsrc allarch
EXTERNALSRC = "${NONAMEOS_SRC}/ui/styles/infobar/slate"

do_configure[noexec] = "1"
do_compile[noexec] = "1"

STYLEDIR = "${datadir}/nonameos/styles/infobar/slate"

# Root-owned, not writable by others: the UI refuses anything else (SafeFile::check)
do_install() {
	install -d -m 0755 ${D}${STYLEDIR} ${D}${STYLEDIR}/images
	install -m 0644 ${S}/manifest.json ${S}/SlateInfobar.qml ${S}/SlateTopStrip.qml ${S}/preview.png \
		${S}/LICENSE.txt ${S}/NOTICE.txt ${D}${STYLEDIR}/
	install -m 0644 ${S}/images/backdrop.png ${S}/images/chip.png ${D}${STYLEDIR}/images/
}

FILES:${PN} = "${STYLEDIR}"
