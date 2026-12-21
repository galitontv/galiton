# Galiton boot picture instead of OpenPLi's (docs/DECISIONS.md "Final name: Galiton").
# bootlogo.mvi is shown by showiframe from /etc/init.d/bootlogo while Linux starts, before Enigma2; it
# also stands in for bootlogo_wait.mvi and backdrop.mvi (OpenPLi's links). switchoff.mvi (deep standby
# on boxes without the "switchoff" feature) gets the same picture where it exists; checked 6 Dec: the
# Zero 4K and Trio packages have none, so on our boxes only bootlogo.mvi changes.
# The .mvi is made on the PC from branding/galiton-bootlogo.png (the cover picture plus the subtitle
# "E2 Linux image", 10 Dec) with build/tools/make_bootlogo.py
# (one H.264 picture, BT.709, ~126 KB since the TV picture, 13 Dec), so the build needs no video encoder.
# OpenPLi's own logo-*.png files in /usr/share/logo are left as they are (used by some skins).

require conf/nonameos-src.inc

GALITON_BOOTLOGO = "${NONAMEOS_SRC}/branding/galiton-bootlogo.mvi"
do_install[file-checksums] += "${GALITON_BOOTLOGO}:True"

do_install:append() {
	for i in ${MVI}; do
		install -m 0644 ${GALITON_BOOTLOGO} ${D}${datadir}/$i
	done
}
