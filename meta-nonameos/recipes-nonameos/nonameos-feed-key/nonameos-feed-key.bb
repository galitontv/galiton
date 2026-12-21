SUMMARY = "Galiton: feed signing key and HTTPS trust; opkg refuses unsigned feeds and unchecked servers"
DESCRIPTION = "Puts the Galiton feed public key in opkg's key store, marked as fully trusted, turns on \
opkg's signature checks for the package list and every package, and makes opkg check the feed's HTTPS \
certificate against the box's public certificate list. Image only: the box needs an opkg built with gpg \
and curl (docs/DECISIONS.md, Signed feed)."
# SECURITY-CRITICAL (update path, trusted key, TLS trust): needs human review.
LICENSE = "GPL-2.0-or-later"
LIC_FILES_CHKSUM = "file://${COREBASE}/meta/files/common-licenses/GPL-2.0-or-later;md5=fed54355545ffd980b814dab4a3b312c"
# 0.6.0 (10 Dec): the LAN test feed's own CA is gone; an upgrade removes /etc/opkg/nonameos-feed-ca.crt.
PV = "0.6.0"
PR = "r0"

# One key per image (conf/layer.conf): the release key in public images, the TEST key in the owner's
# test images (NONAMEOS_IMAGE_KEY_FILE / NONAMEOS_IMAGE_KEY_FPR, set by conf/nonameos-test-image.inc).
# HTTPS trust: the box's public certificate list (ca-certificates), in every image.
NONAMEOS_FEED_KEY = "${NONAMEOS_IMAGE_KEY_FILE}"
# Pin in conf/layer.conf (the image checks it too): NONAMEOS_IMAGE_KEY_FPR.

SRC_URI = "file://${NONAMEOS_FEED_KEY} file://nonameos-signing.conf"
S = "${WORKDIR}"

inherit allarch
DEPENDS = "gnupg-native"
RDEPENDS:${PN} = "opkg gnupg-gpg ca-certificates"

# opkg's key store, made here with the build's gpg (same GnuPG version as the box) and installed as
# plain files: the key, marked fully trusted (ownertrust 5; opkg's TrustOnly refuses other keys).
# Not made in a postinst: in the image build's fake-root step gpg could not save the trust mark.
# The build stops unless the key file holds exactly one key and it is the pinned one.
do_compile() {
	[ -n "${NONAMEOS_IMAGE_KEY_FPR}" ] || bbfatal "NONAMEOS_IMAGE_KEY_FPR is empty (build/tools/feed_key.py create)"
	h=${B}/gpg
	rm -rf $h && install -d -m 0700 $h
	gpg --homedir $h --batch --no-autostart --quiet --import ${WORKDIR}/${NONAMEOS_FEED_KEY}
	fprs=$(gpg --homedir $h --batch --no-autostart --with-colons --list-keys | awk -F: '$1 == "pub" {p = 1; next} p && $1 == "fpr" {print $10; p = 0}')
	[ "$fprs" = "${NONAMEOS_IMAGE_KEY_FPR}" ] || bbfatal "Feed key file holds '$fprs', expected ${NONAMEOS_IMAGE_KEY_FPR}"
	echo "${NONAMEOS_IMAGE_KEY_FPR}:5:" | gpg --homedir $h --batch --no-autostart --quiet --import-ownertrust
	gpg --homedir $h --batch --no-autostart --export-ownertrust | grep -qx "${NONAMEOS_IMAGE_KEY_FPR}:5:" || bbfatal "trust mark not saved"
	gpgconf --homedir $h --kill all 2>/dev/null || true
}

do_install() {
	install -d -m 0700 ${D}${sysconfdir}/opkg/gpg
	install -m 0644 ${B}/gpg/pubring.kbx ${D}${sysconfdir}/opkg/gpg/pubring.kbx
	install -m 0600 ${B}/gpg/trustdb.gpg ${D}${sysconfdir}/opkg/gpg/trustdb.gpg
	# Our private opkg settings (DECISIONS "User feeds in the Store"): signature checks for our feed only.
	install -d -m 0755 ${D}${sysconfdir}/nonameos/opkg
	install -m 0644 ${WORKDIR}/nonameos-signing.conf ${D}${sysconfdir}/nonameos/opkg/nonameos-signing.conf
	grep -qx "option ssl_ca_file ${sysconfdir}/ssl/certs/ca-certificates.crt" ${D}${sysconfdir}/nonameos/opkg/nonameos-signing.conf || bbfatal "ssl_ca_file is not the public list"
}

# Not configuration files: a newer package (a new key) replaces them.
FILES:${PN} = "${sysconfdir}/opkg/gpg ${sysconfdir}/nonameos/opkg/nonameos-signing.conf"
CONFFILES:${PN} = ""
