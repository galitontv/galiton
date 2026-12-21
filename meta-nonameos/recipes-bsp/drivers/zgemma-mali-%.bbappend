# Zgemma's Mali GLES library (libMali.so, with libEGL.so / libGLESv2.so links to it) has no internal name
# (SONAME), like GigaBlue's and Octagon's: the same fix (octagon-opengl-%.bbappend explains it). It is
# Zgemma's own build of the library, not the Trio's file. Only Zgemma boxes use this recipe (H9SE trial
# for a volunteer, owner 20 Dec).
DEPENDS:append = " patchelf-native"

do_install:append() {
	for lib in libMali.so; do
		[ -f ${D}${libdir}/$lib ] || continue
		patchelf --print-soname ${D}${libdir}/$lib | grep -q . || patchelf --set-soname $lib ${D}${libdir}/$lib
	done
	# The library draws straight to the screen buffer (fbdev), but its package has no headers and Mesa's do
	# not describe that window. Qt looks for this one small file before it builds its Mali connector.
	install -d ${D}${includedir}/EGL
	cat > ${D}${includedir}/EGL/fbdev_window.h << EOF
#ifndef NONAMEOS_FBDEV_WINDOW_H
#define NONAMEOS_FBDEV_WINDOW_H
typedef struct fbdev_window { unsigned short width; unsigned short height; } fbdev_window;
#endif
EOF
}
FILES:${PN}-dev += "${includedir}"
