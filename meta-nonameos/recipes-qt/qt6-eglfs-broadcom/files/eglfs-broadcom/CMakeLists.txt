# Qt 6 eglfs device integration for Broadcom-family boxes, built outside Qt as its own plugin.
cmake_minimum_required(VERSION 3.21)
project(eglfs_broadcom LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Gui EglFSDeviceIntegrationPrivate)
qt_standard_project_setup()

# Vu+'s helper library (libvupl) and Broadcom's display library (libnxpl); its .pc file names
# a "libgles" module that does not exist, so the files are looked up directly.
find_path(VUPL_INCLUDE_DIR eglvuplus.h REQUIRED)
find_library(VUPL_LIBRARY vupl REQUIRED)
find_library(NXPL_LIBRARY nxpl REQUIRED)

qt_add_plugin(qeglfs-broadcom-integration SHARED
    PLUGIN_TYPE egldeviceintegrations
    CLASS_NAME QEglFSBroadcomIntegrationPlugin
)
target_sources(qeglfs-broadcom-integration PRIVATE
    qeglfsbroadcommain.cpp
    qeglfsbroadcomintegration.cpp
    qeglfsbroadcomintegration.h
)
target_include_directories(qeglfs-broadcom-integration PRIVATE ${VUPL_INCLUDE_DIR})
# Generic EGL types, no X11
target_compile_definitions(qeglfs-broadcom-integration PRIVATE QT_EGL_NO_X11)
target_link_libraries(qeglfs-broadcom-integration PRIVATE
    Qt6::Gui Qt6::GuiPrivate Qt6::EglFSDeviceIntegrationPrivate ${VUPL_LIBRARY} ${NXPL_LIBRARY})

install(TARGETS qeglfs-broadcom-integration
    LIBRARY DESTINATION ${QT6_INSTALL_PLUGINS}/egldeviceintegrations)
