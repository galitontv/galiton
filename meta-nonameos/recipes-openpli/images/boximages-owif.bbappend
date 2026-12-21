# OpenWebif's box picture: OE-Alliance's picture collection has no multiboxpro.png, so OpenPLi's recipe stops on
# the Maxytec (Novaler) Multibox 4K Pro (found 20 Dec, trial image). The same box's picture is there under its
# Novaler name; use it when the usual name is missing.
do_install:prepend:multiboxpro() {
	[ -e ${S}/boxes/multiboxpro.png ] || cp ${S}/boxes/novaler4kpro.png ${S}/boxes/multiboxpro.png
}
