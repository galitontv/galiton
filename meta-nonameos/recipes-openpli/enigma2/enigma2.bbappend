# Galiton's busy spinner instead of OpenPLi's (owner 14 Dec: option A "Ring").
# Enigma2 loads skin_default/spinner/wait1.png ... waitN.png (up to 64) at start and shows them at
# 100,100, one frame every 0.1 s, while its main loop is busy for more than 2 s (mostly at start-up, over
# our boot picture). OpenPLi ships 7 grey-dot frames of 27 px; ours are 16 frames of 56 px, a faint ring
# with a blue-to-white arc, made on the PC by build/tools/make_spinner.py into branding/spinner.
# Only the pictures change: no Enigma2 code, nothing else in the package.

require conf/nonameos-src.inc

GALITON_SPINNER = "${NONAMEOS_SRC}/branding/spinner"
do_install[file-checksums] += "${GALITON_SPINNER}:True"

do_install:append() {
	spin=${D}${datadir}/enigma2/skin_default/spinner
	rm -f $spin/wait*.png
	install -d $spin
	install -m 0644 ${GALITON_SPINNER}/wait*.png $spin/
}
