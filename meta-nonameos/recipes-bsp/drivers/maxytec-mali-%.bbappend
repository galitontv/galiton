# Maxytec's Mali GLES library (Novaler Multibox SE / 4K Pro trial, owner 20 Dec) draws straight to the screen
# buffer (fbdev), like Zgemma's (zgemma-mali-%.bbappend). Its recipe already gives the library its name; it
# only lacks the small header Qt looks for before it builds its Mali connector.
do_install:append() {
	install -d ${D}${includedir}/EGL
	cat > ${D}${includedir}/EGL/fbdev_window.h << EOF
#ifndef NONAMEOS_FBDEV_WINDOW_H
#define NONAMEOS_FBDEV_WINDOW_H
typedef struct fbdev_window { unsigned short width; unsigned short height; } fbdev_window;
#endif
EOF
}
FILES:${PN}-dev += "${includedir}"
