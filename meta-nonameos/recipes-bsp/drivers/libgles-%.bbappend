# Vu+ ships its GLES driver (libv3ddriver.so, with libEGL.so/libGLESv2.so linking to it) and
# libnxpl.so without an internal name (SONAME). Everything linked against them then records the
# build server's full path (/build/.../recipe-sysroot/usr/lib/libGLESv2.so) and cannot load on the
# box: Qt's own graphics libraries included. Giving the files their names fixes it at the source.
DEPENDS:append = " patchelf-native"

do_install:append() {
	for lib in libv3ddriver.so libnxpl.so; do
		[ -f ${D}${libdir}/$lib ] || continue
		patchelf --print-soname ${D}${libdir}/$lib | grep -q . || patchelf --set-soname $lib ${D}${libdir}/$lib
	done
}
