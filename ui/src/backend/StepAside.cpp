// HUMAN REVIEW (graphics): see StepAside.h. Used only on a box without the layer switch.
#include "backend/StepAside.h"
#include "logging/Log.h"

#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QPointer>
#include <QTimer>
#include <QWindow>

#ifdef Q_OS_LINUX
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <linux/fb.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

#include <memory>
#include <utility>

namespace {
constexpr qint64 kChunk = 256 * 1024;

// A plain file (PC tests): the same bytes are zeroed, nothing else.
bool clearPlainFile(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadWrite))
        return false;
    const QByteArray zeros(kChunk, '\0');
    for (qint64 left = file.size(); left > 0;) {
        const qint64 n = qMin(left, kChunk);
        if (file.write(zeros.constData(), n) != n)
            return false;
        left -= n;
    }
    return file.flush();
}
}

StepAside::StepAside(Actions actions)
    : m_actions(std::move(actions))
{
}

void StepAside::setWanted(bool wanted)
{
    if (wanted == m_active)
        return;
    m_active = wanted;
    const int round = ++*m_round;
    if (wanted) {
        // Order matters: first no more frames from Qt, then the picture memory is ours to clear.
        if (m_actions.showWindow)
            m_actions.showWindow(false);
        if (m_actions.resizeLayer)
            m_actions.resizeLayer(true);
        const bool cleared = m_actions.clearScreen ? m_actions.clearScreen() : false;
        qCInfo(lcBackend) << "Stepping aside for Enigma2: window hidden," << (cleared ? "screen cleared" : "screen NOT cleared");
        if (m_actions.keepFirstHalf) {
            const std::weak_ptr<int> alive = m_round;
            const auto check = m_actions.keepFirstHalf;
            for (const int ms : std::as_const(m_actions.lateChecksMs)) {
                QTimer::singleShot(ms, [alive, round, check, ms] {
                    const auto now = alive.lock();
                    if (!now || *now != round)
                        return;   // back from Enigma2 (or a newer handover) since
                    if (check())
                        qCInfo(lcBackend) << "Step aside: our last frame came back after the clear; first half shown again after" << ms << "ms";
                });
            }
        }
    } else {
        if (m_actions.resizeLayer)
            m_actions.resizeLayer(false);
        if (m_actions.showWindow)
            m_actions.showWindow(true);
        qCInfo(lcBackend) << "Back from Enigma2: window shown";
    }
}

StepAside::Actions StepAside::boxActions(const QString &framebuffer)
{
    Actions actions;
    // Only the windows we hid are shown again.
    auto hidden = std::make_shared<QList<QPointer<QWindow>>>();
    actions.showWindow = [hidden](bool visible) {
        // The UI has one window (Main.qml). Hidden, it stays the focus window on eglfs (Qt 6.12
        // QEglFSWindow::setVisible changes no focus with one window), so the remote's keys still
        // reach our handover layer, which passes them to Enigma2.
        if (!visible) {
            const auto windows = QGuiApplication::topLevelWindows();
            for (QWindow *window : windows) {
                if (window->isVisible()) {
                    hidden->append(window);
                    window->setVisible(false);
                }
            }
            return;
        }
        for (const QPointer<QWindow> &window : std::as_const(*hidden)) {
            if (window)
                window->setVisible(true);
        }
        hidden->clear();
    };
    actions.clearScreen = [framebuffer] { return clearFramebuffer(framebuffer); };
    actions.keepFirstHalf = [framebuffer] { return keepFirstHalf(framebuffer); };
    // Only a layer bigger than Full HD (our UI started sharper: wider or taller) is changed, and only back
    // to the size it had
    auto ours = std::make_shared<QSize>();
    actions.resizeLayer = [framebuffer, ours](bool forEnigma2) {
        if (forEnigma2) {
            const QSize now = layerSize(framebuffer);
            *ours = now.width() > 1920 || now.height() > 1080 ? now : QSize();
            if (ours->isEmpty())
                return;
            const bool ok = setLayerSize(1920, 1080, framebuffer);
            qCInfo(lcBackend) << "Screen layer for Enigma2: 1920x1080" << (ok ? "set" : "NOT set") << "(ours:" << *ours << ")";
            return;
        }
        if (ours->isEmpty())
            return;
        const bool ok = setLayerSize(ours->width(), ours->height(), framebuffer);
        qCInfo(lcBackend) << "Screen layer back to" << *ours << (ok ? "" : "FAILED");
        *ours = QSize();
    };
    return actions;
}

bool StepAside::clearFramebuffer(const QString &path)
{
    if (QFileInfo(path).isFile())
        return clearPlainFile(path);
#ifdef Q_OS_LINUX
    const int fd = ::open(QFile::encodeName(path).constData(), O_RDWR | O_CLOEXEC);
    if (fd < 0) {
        qCWarning(lcBackend) << "Step aside: cannot open" << path << std::strerror(errno);
        return false;
    }
    fb_var_screeninfo var {};
    fb_fix_screeninfo fix {};
    if (::ioctl(fd, FBIOGET_VSCREENINFO, &var) < 0 || ::ioctl(fd, FBIOGET_FSCREENINFO, &fix) < 0) {
        qCWarning(lcBackend) << "Step aside: not a picture memory:" << path << std::strerror(errno);
        ::close(fd);
        return false;
    }
    // Both halves (yres_virtual), never past the memory the driver gives (smem_len)
    qint64 size = qint64(fix.line_length) * var.yres_virtual;
    if (size <= 0 || size > qint64(fix.smem_len))
        size = fix.smem_len;
    const QByteArray zeros(kChunk, '\0');
    bool ok = true;
    for (qint64 done = 0; done < size && ok;) {
        const qint64 n = qMin(size - done, kChunk);
        ok = ::pwrite(fd, zeros.constData(), size_t(n), off_t(done)) == n;
        done += n;
    }
    if (!ok)
        qCWarning(lcBackend) << "Step aside: clearing" << path << "failed:" << std::strerror(errno);
    var.xoffset = 0;
    var.yoffset = 0;
    if (::ioctl(fd, FBIOPAN_DISPLAY, &var) < 0) {
        qCWarning(lcBackend) << "Step aside: showing the first half failed:" << std::strerror(errno);
        ok = false;
    }
    ::close(fd);
    return ok;
#else
    qCWarning(lcBackend) << "Step aside: no picture memory on this system:" << path;
    return false;
#endif
}

bool StepAside::keepFirstHalf(const QString &path)
{
#ifdef Q_OS_LINUX
    if (QFileInfo(path).isFile())
        return false;
    const int fd = ::open(QFile::encodeName(path).constData(), O_RDWR | O_CLOEXEC);
    if (fd < 0)
        return false;
    fb_var_screeninfo var {};
    fb_fix_screeninfo fix {};
    if (::ioctl(fd, FBIOGET_VSCREENINFO, &var) < 0 || ::ioctl(fd, FBIOGET_FSCREENINFO, &fix) < 0
            || var.yoffset == 0) {
        ::close(fd);
        return false;
    }
    // The second half only: from the line after the first half to the end of the two halves
    const qint64 from = qint64(fix.line_length) * var.yres;
    qint64 to = qint64(fix.line_length) * var.yres_virtual;
    if (to <= 0 || to > qint64(fix.smem_len))
        to = fix.smem_len;
    const QByteArray zeros(kChunk, '\0');
    for (qint64 done = from; done < to;) {
        const qint64 n = qMin(to - done, kChunk);
        if (::pwrite(fd, zeros.constData(), size_t(n), off_t(done)) != n)
            break;
        done += n;
    }
    var.xoffset = 0;
    var.yoffset = 0;
    const bool ok = ::ioctl(fd, FBIOPAN_DISPLAY, &var) == 0;
    if (!ok)
        qCWarning(lcBackend) << "Step aside: showing the first half again failed:" << std::strerror(errno);
    ::close(fd);
    return ok;
#else
    Q_UNUSED(path);
    return false;
#endif
}

QSize StepAside::layerSize(const QString &path)
{
#ifdef Q_OS_LINUX
    if (QFileInfo(path).isFile())
        return QSize();
    const int fd = ::open(QFile::encodeName(path).constData(), O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return QSize();
    fb_var_screeninfo var {};
    const bool ok = ::ioctl(fd, FBIOGET_VSCREENINFO, &var) == 0;
    ::close(fd);
    return ok ? QSize(int(var.xres), int(var.yres)) : QSize();
#else
    Q_UNUSED(path);
    return QSize();
#endif
}

bool StepAside::setLayerSize(int width, int height, const QString &path)
{
#ifdef Q_OS_LINUX
    if (QFileInfo(path).isFile())
        return false;
    const int fd = ::open(QFile::encodeName(path).constData(), O_RDWR | O_CLOEXEC);
    if (fd < 0) {
        qCWarning(lcBackend) << "Screen layer: cannot open" << path << std::strerror(errno);
        return false;
    }
    fb_var_screeninfo var {};
    bool ok = ::ioctl(fd, FBIOGET_VSCREENINFO, &var) == 0;
    if (ok) {
        var.xres = var.xres_virtual = quint32(width);
        var.yres = quint32(height);
        var.yres_virtual = quint32(height) * 2;
        var.xoffset = var.yoffset = 0;
        ok = ::ioctl(fd, FBIOPUT_VSCREENINFO, &var) == 0;
        if (!ok)
            qCWarning(lcBackend) << "Screen layer: the driver refused" << width << "x" << height << std::strerror(errno);
    }
    // What the driver really made (it may round or keep the old size)
    if (ok && ::ioctl(fd, FBIOGET_VSCREENINFO, &var) == 0)
        ok = int(var.xres) == width && int(var.yres) == height;
    ::close(fd);
    return ok;
#else
    Q_UNUSED(width);
    Q_UNUSED(height);
    Q_UNUSED(path);
    return false;
#endif
}
