// Copyright (C) 2016 The Qt Company Ltd.
// Copyright (C) 2021 OpenPLi (eglfs_libvupl for Qt 5), 2026 NoNameOS (Qt 6 port)
// SPDX-License-Identifier: LGPL-3.0-only

#ifndef QEGLFSBROADCOMINTEGRATION_H
#define QEGLFSBROADCOMINTEGRATION_H

#include <private/qeglfsdeviceintegration_p.h>

#include <QByteArray>
#include <QSize>

class QTimer;

QT_BEGIN_NAMESPACE

// Broadcom-family boxes: the UI gets its own graphics layer above the video,
// set up through the box maker's driver. Vu+ (libvupl) is the first backend.
class QEglFSBroadcomIntegration : public QEglFSDeviceIntegration
{
public:
    void platformInit() override;
    void platformDestroy() override;
    EGLNativeDisplayType platformDisplay() const override;
    EGLDisplay createDisplay(EGLNativeDisplayType nativeDisplay) override;
    QSize screenSize() const override;
    QSurfaceFormat surfaceFormatFor(const QSurfaceFormat &inputFormat) const override;
    EGLNativeWindowType createNativeWindow(QPlatformWindow *platformWindow, const QSize &size,
                                           const QSurfaceFormat &format) override;
    void destroyNativeWindow(EGLNativeWindowType window) override;
    bool hasCapability(QPlatformIntegration::Capability cap) const override;
    // "nonameos_setlayervisible": a void (*)(bool) the UI calls to hide its whole layer while
    // Enigma2's own screen is shown (handover), and to show it again after.
    void *nativeResourceForIntegration(const QByteArray &name) override;

private:
    void placeWindow(const char *why);
    void checkVideoMode();
    static void setLayerVisible(bool visible);

    QSize m_screenSize;
    void *m_window = nullptr;
    int m_client = -1;
    QSize m_windowSize;
    QTimer *m_modeWatch = nullptr;
    QByteArray m_videoMode;
    void *m_platform = nullptr;
    bool m_ready = false;
};

QT_END_NAMESPACE

#endif
