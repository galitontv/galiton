# SECURITY-CRITICAL (human review): Interface sharpness WQHD on the GigaBlue UHD Trio 4K (DECISIONS, 9 Dec).
# GigaBlue's closed screen driver (hi_fb.ko) refuses any screen layer over 1920x1080. hifb-wqhd.py raises
# that limit to 2560x2160 the way OE-Alliance/OpenATV's published WQHD patch does (same 4 bytes, other
# numbers; owner 10 Dec: five sharpness choices), only when the exact expected bytes are found once. Only
# then the marker file /usr/share/nonameos/screen-wqhd is installed (it holds the largest size): without it
# our UI offers Full HD only. No other driver change, no kernel change; the load file and the driver's screen
# memory (48 MB: two 2560x2160 pictures need 42 MB) stay as OpenPLi ships them. OpenPLi's own recipe patches hisi-ir.ko the
# same way (remote keys). Licence note: About -> Licenses and the forum post say the limit was raised.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI += "file://hifb-wqhd.py"
FILES:${PN} += "${datadir}/nonameos/screen-wqhd"

do_install:append() {
	if python3 ${WORKDIR}/hifb-wqhd.py ${D}${base_libdir}/modules/${KV}/extra/hi_fb.ko; then
		install -d ${D}${datadir}/nonameos
		echo "2560x2160" > ${D}${datadir}/nonameos/screen-wqhd
		chmod 0644 ${D}${datadir}/nonameos/screen-wqhd
	else
		bbwarn "hi_fb.ko not patched (unknown driver): the Trio offers Full HD only"
	fi
}
