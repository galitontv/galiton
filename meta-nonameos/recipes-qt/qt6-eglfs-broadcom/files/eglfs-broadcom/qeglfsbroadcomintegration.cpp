// Copyright (C) 2016 The Qt Company Ltd.
// Copyright (C) 2021 OpenPLi (eglfs_libvupl for Qt 5), 2026 NoNameOS (Qt 6 port)
// SPDX-License-Identifier: LGPL-3.0-only

#include "qeglfsbroadcomintegration.h"

#include <QFile>
#include <QLoggingCategory>
#include <QTimer>

#include <eglvuplus.h>

QT_BEGIN_NAMESPACE

Q_LOGGING_CATEGORY(lcBroadcom, "nonameos.graphics")

namespace {
// The UI layer sits above the video; Enigma2's own picture (handover) uses the layers below.
constexpr uint32_t kUiLayer = 10;

// The one integration of this process (eglfs makes exactly one), for setLayerVisible.
QEglFSBroadcomIntegration *g_integration = nullptr;

// The box's active output mode, e.g. "1080p50" (read-only).
QByteArray currentVideoMode()
{
    QFile file(QStringLiteral("/proc/stb/video/videomode"));
    if (!file.open(QIODevice::ReadOnly))
        return QByteArray();
    return file.readAll().trimmed();
}
}

// Screen size: EGLFS_BROADCOM_SIZE=1280x720 if set, else 1920x1080 (our canvas).
void QEglFSBroadcomIntegration::platformInit()
{
    m_screenSize = QSize(1920, 1080);
    const QList<QByteArray> size = qgetenv("EGLFS_BROADCOM_SIZE").split('x');
    if (size.size() == 2 && size.at(0).toInt() > 0 && size.at(1).toInt() > 0)
        m_screenSize = QSize(size.at(0).toInt(), size.at(1).toInt());

    float aspect = 1.0f;
    if (VUGLES_InitPlatformAndDefaultDisplay("NoNameOS", &aspect, m_screenSize.width(), m_screenSize.height())
        != vuInitSuccess) {
        qCCritical(lcBroadcom) << "Vu+ graphics driver did not start";
        return;
    }
    VUGLES_RegisterDisplayPlatform(&m_platform);
    m_ready = true;
    qCInfo(lcBroadcom) << "Vu+ graphics driver ready," << m_screenSize;
}

void QEglFSBroadcomIntegration::platformDestroy()
{
    if (!m_ready)
        return;
    VUGLES_UnregisterDisplayPlatform(m_platform);
    VUGLES_TermPlatform();
    m_ready = false;
}

EGLNativeDisplayType QEglFSBroadcomIntegration::platformDisplay() const
{
    return EGL_DEFAULT_DISPLAY;
}

EGLDisplay QEglFSBroadcomIntegration::createDisplay(EGLNativeDisplayType nativeDisplay)
{
    Q_UNUSED(nativeDisplay);
    const EGLDisplay display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (display == EGL_NO_DISPLAY)
        qCCritical(lcBroadcom) << "No EGL display from the Vu+ driver";
    return display;
}

QSize QEglFSBroadcomIntegration::screenSize() const
{
    return m_screenSize;
}

// See-through pixels need an alpha channel, so the video shows below the UI.
QSurfaceFormat QEglFSBroadcomIntegration::surfaceFormatFor(const QSurfaceFormat &inputFormat) const
{
    QSurfaceFormat format = inputFormat;
    format.setRedBufferSize(8);
    format.setGreenBufferSize(8);
    format.setBlueBufferSize(8);
    format.setAlphaBufferSize(8);
    return format;
}

EGLNativeWindowType QEglFSBroadcomIntegration::createNativeWindow(QPlatformWindow *platformWindow, const QSize &size,
                                                                  const QSurfaceFormat &format)
{
    Q_UNUSED(platformWindow);
    Q_UNUSED(format);
    if (!m_ready)
        return 0;
    VUGLES_NativeWindowInfo info;
    VUGLES_GetDefaultNativeWindowInfo(&info);
    info.width = size.width();
    info.height = size.height();
    info.x = 0;
    info.y = 0;
    // Driver default for stretch (off). Connector 0.1.2 turned it on and the screen went black a
    // few seconds after the UI started, so the window is made exactly as in 0.1.0 and 0.1.1.
    info.zOrder = kUiLayer;
    void *window = VUGLES_CreateNativeWindow(&info);
    if (!window) {
        qCCritical(lcBroadcom) << "Vu+ driver could not make a window of" << size;
        return 0;
    }
    m_window = window;
    m_client = VUGLES_GetClientID(window);
    g_integration = this;
    m_windowSize = size;
    m_videoMode = currentVideoMode();
    placeWindow("start");
    qCInfo(lcBroadcom) << "UI window" << size << "on graphics client" << m_client << "virtual screen"
                       << m_screenSize << "output" << m_videoMode;

    // The compositor maps our virtual screen to the output size it has when we place the layer, and
    // does not redo that when the output changes later (Settings -> Resolution, or Enigma2's own
    // automatic 50/60 Hz switching on a zap). So watch the active mode and place the layer again.
    // One small /proc read per second, in the GUI thread.
    if (!m_modeWatch) {
        m_modeWatch = new QTimer;
        m_modeWatch->setInterval(1000);
        QObject::connect(m_modeWatch, &QTimer::timeout, m_modeWatch, [this] { checkVideoMode(); });
        m_modeWatch->start();
    }
    // Placing the layer before the UI has drawn anything is ignored by the driver at outputs other
    // than 1080p (owner at 720p, connector 0.1.1 and 0.1.3); placing it while the UI is drawing works.
    // So place it once more when the first pictures are on screen.
    QTimer::singleShot(2000, m_modeWatch, [this] { placeWindow("UI drawing"); });
    return EGLNativeWindowType(window);
}

// HUMAN REVIEW (driver code): the layer's position is given in a virtual screen of our canvas size,
// not in real output pixels. The box's compositor scales that virtual screen to the output (480i,
// 576i, 720p, 1080p, 2160p). Without it a 1920x1080 layer on a 720p output sticks out and only its
// top-left part shows. Only the two client calls: the window EGL draws into is never touched again
// (connector 0.1.2 also called VUGLES_UpdateNativeWindow with stretch on, and the screen went black).
void QEglFSBroadcomIntegration::placeWindow(const char *why)
{
    if (!m_window || m_client < 0)
        return;
    VUGLES_SetVirtualDisplay(m_client, m_screenSize.width(), m_screenSize.height(), true);
    // Centered on the virtual screen (full screen when the size matches).
    const vuRect rect = { int16_t((m_screenSize.width() - m_windowSize.width()) / 2),
                          int16_t((m_screenSize.height() - m_windowSize.height()) / 2),
                          uint16_t(m_windowSize.width()), uint16_t(m_windowSize.height()) };
    VUGLES_SetPosition(m_client, rect, true);
    qCInfo(lcBroadcom) << "UI layer placed (" << why << ") for output" << m_videoMode;
}

// HUMAN REVIEW (driver code): handover. Our see-through pixels covered Enigma2's own menus once the
// layer was placed (connector 0.1.3+): the TV showed only the video. Hiding the whole layer lets
// Enigma2's picture show; the window EGL draws into is not touched.
void QEglFSBroadcomIntegration::setLayerVisible(bool visible)
{
    if (!g_integration || g_integration->m_client < 0)
        return;
    VUGLES_SetVisible(g_integration->m_client, visible);
    qCInfo(lcBroadcom) << "UI layer" << (visible ? "shown" : "hidden (Enigma2 screen)");
}

void *QEglFSBroadcomIntegration::nativeResourceForIntegration(const QByteArray &name)
{
    if (name == "nonameos_setlayervisible")
        return reinterpret_cast<void *>(&QEglFSBroadcomIntegration::setLayerVisible);
    return QEglFSDeviceIntegration::nativeResourceForIntegration(name);
}

void QEglFSBroadcomIntegration::checkVideoMode()
{
    const QByteArray mode = currentVideoMode();
    if (mode.isEmpty() || mode == m_videoMode)
        return;
    m_videoMode = mode;
    placeWindow("output changed");
    // The output can take a moment to settle after a switch: place it once more a little later.
    QTimer::singleShot(1500, m_modeWatch, [this] { placeWindow("output settled"); });
}

void QEglFSBroadcomIntegration::destroyNativeWindow(EGLNativeWindowType window)
{
    if (reinterpret_cast<void *>(window) == m_window) {
        delete m_modeWatch;
        m_modeWatch = nullptr;
        m_window = nullptr;
        m_client = -1;
    }
    if (window)
        VUGLES_DestroyNativeWindow(reinterpret_cast<void *>(window));
}

bool QEglFSBroadcomIntegration::hasCapability(QPlatformIntegration::Capability cap) const
{
    // One full-screen window, drawn from the GUI thread: the safe choice with this driver.
    Q_UNUSED(cap);
    return false;
}

QT_END_NAMESPACE
