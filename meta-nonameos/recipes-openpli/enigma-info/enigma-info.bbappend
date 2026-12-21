# Galiton's name in Enigma2's image info (/usr/lib/enigma.info), owner 13 Dec: the boot slot list and
# Enigma2's About showed "OpenPLi homebuild", as if this were a plain OpenPLi build. Only the name fields
# change: displaydistro and imgversion (slot list: "Galiton Beta 1 rev <commit> (<date>)"); distro, feeds
# and every hardware field stay OpenPLi's. basedistro keeps "OpenPLi" for our Software update line
# ("Based on OpenPLi <commit>"). The checksum OpenPLi adds is made again over the changed file.
GALITON_DISPLAYDISTRO ?= "Galiton"
GALITON_IMGVERSION ?= "Beta 1"

do_install:append() {
	sed -i -e "/^checksum=/d" \
		-e "s/^displaydistro=.*/displaydistro='${GALITON_DISPLAYDISTRO}'/" \
		-e "s/^imgversion=.*/imgversion='${GALITON_IMGVERSION}'/" \
		${D}${INFOFILE}
	printf "basedistro='OpenPLi'\n" >> ${D}${INFOFILE}
	printf "checksum=%s\n" $(md5sum "${D}${INFOFILE}" | awk '{print $1}') >> ${D}${INFOFILE}
}
