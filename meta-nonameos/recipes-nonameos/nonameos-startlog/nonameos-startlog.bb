SUMMARY = "Galiton start-up log: records the first starts after an install"
DESCRIPTION = "Saves kernel messages, box details and our logs, masked, in one zip on a USB stick (else on the box) \
for every start until Home appears once; later only when a stick holds the opt-in file. Test images only for now \
(docs/DECISIONS.md, Start-up USB log). Image only: Software update does not carry it."
LICENSE = "GPL-2.0-or-later"
LIC_FILES_CHKSUM = "file://${COREBASE}/meta/files/common-licenses/GPL-2.0-or-later;md5=fed54355545ffd980b814dab4a3b312c"
PV = "0.1.0"
# r1: monotonic clock (box clock jumps at boot), hang-up ignored, output to /tmp/nonameos-startlog.out
# r2: shutdown save on the box only, at normal priority; early stop signal kept; ionice best-effort
# r3: zip dates before 1980 (clock not set yet) -> 1 Jan 1980; notes printed to the output file
# r4: every http/https link masked whole (owner's security review 6 Dec)
PR = "r5"

SRC_URI = "file://nonameos-startlog file://nonameos-startlog.init"
S = "${WORKDIR}"

inherit update-rc.d allarch
INITSCRIPT_NAME = "nonameos-startlog"
# Early in Enigma2's runlevel (before the UI's 99); asked to save first when the box shuts down
INITSCRIPT_PARAMS = "start 03 3 . stop 00 0 6 ."

# Standard library only: zipfile, hashlib, json, shutil, glob
RDEPENDS:${PN} = "python3-core python3-compression python3-crypt python3-json python3-shell"

do_install() {
	install -d ${D}${bindir} ${D}${sysconfdir}/init.d
	install -m 0755 ${WORKDIR}/nonameos-startlog ${D}${bindir}/nonameos-startlog
	install -m 0755 ${WORKDIR}/nonameos-startlog.init ${D}${sysconfdir}/init.d/nonameos-startlog
}
