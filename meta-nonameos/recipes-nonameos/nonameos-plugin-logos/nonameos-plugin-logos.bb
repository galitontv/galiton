SUMMARY = "Galiton: tile pictures and sharp logos of plugins for the Galiton UI"
DESCRIPTION = "High-resolution copies (<icon>_hd.png) of the logos of Enigma2 plugins in the image and the plugin feed, upscaled from each plugin's own logo. Our UI shows them on Home and My apps; Enigma2 keeps the original files. Also the plugin tile pack (/usr/share/nonameos/plugin-tiles): a finished tile and a see-through logo per plugin, found by the plugin's folder name."
# Each picture is made from the plugin's own logo and keeps that plugin's licence, or is our own drawing
# (GPL-2.0-or-later): see the two tables in branding/plugin-logos/README.md. Only open licences are copied;
# this package adds no other content. The label lists every licence of those tables.
LICENSE = "GPL-2.0-only & GPL-2.0-or-later & GPL-3.0-only & PD"
LIC_FILES_CHKSUM = "file://${COREBASE}/meta/files/common-licenses/GPL-2.0-only;md5=801f80980d171dd6425610833a22dbe6 \
                    file://${COREBASE}/meta/files/common-licenses/GPL-2.0-or-later;md5=fed54355545ffd980b814dab4a3b312c \
                    file://${COREBASE}/meta/files/common-licenses/GPL-3.0-only;md5=c79ff39f19dfec6d293b95dea7b07891 \
                    file://${COREBASE}/meta/files/common-licenses/PD;md5=b3597d12946881e13cb3b548d1173851"
# 1.2.1: our own see-through logo for Dream-Explorer (owner, 27 Dec)
# 1.2.0: 114 more plugin tiles, logos 10 % see-through on the full tiles; SetPicon's sharp logo removed (TV
#        channel logos, brands) (owner, 22 Dec)
# 1.1.0: the plugin tile pack (22 Dec, DECISIONS "Plugin tile pictures: one pack")
# 1.0.2: every plugin of the images and plugin feeds with an open licence (owner, 14 Dec; 30 pictures,
#        brand logos and AudioSync left out: branding/plugin-logos/exclude.txt, README)
# 1.0.1: licence label GPL-2.0-only (13 Dec)
# 1.0.0: 7 plugins of the beta images (12 Dec; brand logos left out)
PV = "1.2.1"

require conf/nonameos-src.inc
inherit externalsrc allarch python3native
EXTERNALSRC = "${NONAMEOS_SRC}/branding/plugin-logos"
SRC_URI = "file://check-tiles.py"

do_configure[noexec] = "1"
do_compile[noexec] = "1"

PLUGINS = "${libdir}/enigma2/python/Plugins"
TILES = "${datadir}/nonameos/plugin-tiles"

# Only <Extensions|SystemPlugins>/<Plugin>/<name>_hd.png or _hd.jpg: never code, never an original file. A folder of a
# plugin that is not installed holds just the picture; Enigma2 skips folders without plugin.py.
do_install() {
	cd ${S}
	for f in $(find Extensions SystemPlugins -mindepth 2 -maxdepth 2 -type f \( -name '*_hd.png' -o -name '*_hd.jpg' \) 2>/dev/null | sort); do
		install -D -m 0644 "$f" "${D}${PLUGINS}/$f"
	done
	n=$(find ${D}${PLUGINS} -type f | wc -l)
	[ "$n" -gt 0 ] || bbfatal "no plugin logos found in ${S}"
	extra=$(find ${D}${PLUGINS} -type f ! -name '*_hd.png' ! -name '*_hd.jpg')
	[ -z "$extra" ] || bbfatal "only *_hd.png / *_hd.jpg may be installed: $extra"

	# The tile pack (made by build/tools/plugin_tiles.py). SECURITY-CRITICAL (human review): check-tiles.py
	# allows only tile pictures and glow.json; run on our source, then on what goes into the package.
	${PYTHON} ${WORKDIR}/check-tiles.py ${S}/tiles || bbfatal "branding/plugin-logos/tiles holds something unexpected (see above)"
	install -d ${D}${TILES}/full ${D}${TILES}/logo
	install -m 0644 ${S}/tiles/full/*.jpg ${D}${TILES}/full/
	install -m 0644 ${S}/tiles/logo/*.png ${D}${TILES}/logo/
	install -m 0644 ${S}/tiles/glow.json ${D}${TILES}/glow.json
	${PYTHON} ${WORKDIR}/check-tiles.py ${D}${TILES} || bbfatal "the tile pack in the package is not right (see above)"
	other=$(find ${D} ! -type d ! -path "${D}${PLUGINS}/*" ! -path "${D}${TILES}/*")
	[ -z "$other" ] || bbfatal "nothing else may be in this package: $other"
}

FILES:${PN} = "${PLUGINS} ${TILES}"
