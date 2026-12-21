# Octagon's Mali GLES library (the Trio's exact file) (libMali.so, with libEGL.so / libGLESv2.so links to it) has no
# internal name (SONAME), like the Vu+ driver (libgles-%.bbappend). Everything linked against it would
# then record the build server's full path and cannot load on the box: Qt's own graphics libraries
# included. Giving the file its name fixes it at the source. Only Octagon boxes use this recipe (blind beta models, DECISIONS 15 Dec).
DEPENDS:append = " patchelf-native"

do_install:append() {
	for lib in libMali.so; do
		[ -f ${D}${libdir}/$lib ] || continue
		patchelf --print-soname ${D}${libdir}/$lib | grep -q . || patchelf --set-soname $lib ${D}${libdir}/$lib
	done
}
