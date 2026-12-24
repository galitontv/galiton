SUMMARY = "Galiton Bridge: Enigma2 plugin the Galiton UI talks to"
DESCRIPTION = "WebSocket server on 127.0.0.1 with a token; developer mode off by default."
LICENSE = "GPL-2.0-or-later"
LIC_FILES_CHKSUM = "file://${COREBASE}/meta/files/common-licenses/GPL-2.0-or-later;md5=fed54355545ffd980b814dab4a3b312c"
PV = "0.75.0"

require conf/nonameos-src.inc
inherit externalsrc allarch
EXTERNALSRC = "${NONAMEOS_SRC}/bridge/NoNameOSBridge"

RDEPENDS:${PN} = "enigma2 python3-twisted-core python3-crypt python3-threading python3-sqlite3 python3-xml"
# unicodedata (IPTV search, picon names) is in python3-core

do_configure[noexec] = "1"
do_compile[noexec] = "1"

PLUGINDIR = "${libdir}/enigma2/python/Plugins/Extensions/NoNameOSBridge"

do_install() {
	install -d ${D}${PLUGINDIR}
	install -m 0644 ${S}/*.py ${D}${PLUGINDIR}/
}

FILES:${PN} = "${PLUGINDIR}"
