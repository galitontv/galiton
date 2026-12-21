#include "input/BoxRemote.h"
#include "logging/Log.h"

#include <QCoreApplication>
#include <QDataStream>
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QKeyEvent>
#include <QWindow>

#ifdef Q_OS_LINUX
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <linux/input.h>
#include <sys/ioctl.h>
#include <unistd.h>
#endif

namespace {
// Keys only a TV remote (or a box's front panel) has, never a plain PC keyboard: a device with one
// of them is a remote. Linux codes from linux/input-event-codes.h, written out so the PC test needs
// no Linux headers. Arrow keys, Menu and Power are left out: keyboards have them too.
constexpr int kRemoteKeys[] = {
    352,        // KEY_OK
    174,        // KEY_EXIT
    398, 399, 400, 401,   // KEY_RED, KEY_GREEN, KEY_YELLOW, KEY_BLUE
    402, 403,   // KEY_CHANNELUP, KEY_CHANNELDOWN
    365,        // KEY_EPG
};
constexpr int kKeyMax = 0x2ff;   // KEY_MAX
}

bool BoxRemote::hasRemoteKeys(const unsigned char *bits, int bytes)
{
    for (int code : kRemoteKeys) {
        if (code / 8 < bytes && (bits[code / 8] >> (code % 8)) & 1)
            return true;
    }
    return false;
}

bool BoxRemote::loadKeys(const QString &keymap)
{
    QFile file(keymap);
    if (!file.open(QIODevice::ReadOnly)) {
        qCWarning(lcUi) << "Cannot read remote key table" << keymap;
        return false;
    }
    // Same big-endian version-1 QMAP records as make-qmap.py and Qt's evdev handler.
    QDataStream in(&file);
    quint32 magic, version, count, compose;
    in >> magic >> version >> count >> compose;
    if (in.status() != QDataStream::Ok || magic != 0x514d4150 || version != 1
        || count == 0 || count > 1024 || compose != 0 || file.size() != 16 + 12 * count) {
        qCWarning(lcUi) << "Invalid or unsupported remote key table";
        return false;
    }
    for (quint32 i = 0; i < count; ++i) {
        quint16 code, unicode, special;
        quint32 qt;
        quint8 modifiers, flags;
        in >> code >> unicode >> qt >> modifiers >> flags >> special;
        if (modifiers || flags || special || qt == 0 || qt > 0x01ffffff || m_keys.contains(code)) {
            qCWarning(lcUi) << "Unsupported remote key mapping";
            m_keys.clear();
            return false;
        }
        m_keys.insert(code, {int(qt), unicode});
    }
    if (in.status() != QDataStream::Ok) {
        m_keys.clear();
        return false;
    }
    qCInfo(lcUi) << "Remote key table" << keymap << m_keys.size() << "keys";
    return true;
}

bool BoxRemote::open()
{
    close();
#ifdef Q_OS_LINUX
    const QString keymap = qEnvironmentVariable("NONAMEOS_REMOTE_KEYMAP", "/usr/share/nonameos/remote.qmap");
    if (!loadKeys(keymap))
        return false;
    // NONAMEOS_REMOTE_DEVICE (test tools, one box by hand): only these devices, comma separated.
    // Otherwise every /dev/input/event* with remote keys: the remote, a second remote (Bluetooth),
    // the front panel buttons. A plain USB keyboard or mouse is left alone, as Enigma2 does.
    const QString fixed = qEnvironmentVariable("NONAMEOS_REMOTE_DEVICE");
    if (!fixed.isEmpty()) {
        for (const QString &path : fixed.split(QLatin1Char(','), Qt::SkipEmptyParts))
            openDevice(path.trimmed(), false);
    } else {
        QDir dir(QStringLiteral("/dev/input"));
        const QStringList names = dir.entryList({QStringLiteral("event*")}, QDir::System, QDir::Name);
        // event2 before event10
        QStringList sorted = names;
        std::sort(sorted.begin(), sorted.end(), [](const QString &a, const QString &b) {
            return a.mid(5).toInt() < b.mid(5).toInt();
        });
        for (const QString &name : sorted)
            openDevice(dir.filePath(name), true);
    }
    if (m_devices.isEmpty()) {
        qCWarning(lcUi) << "No remote control could be taken";
        close();
        return false;
    }
    QStringList paths;
    for (const Device &d : std::as_const(m_devices))
        paths << d.path;
    // nonameos-try looks for this line: once it is in the log, a crash must not fall back to software.
    qCInfo(lcUi).noquote() << "Remote grabbed exclusively:" << paths.join(QStringLiteral(", "))
                           << m_keys.size() << "keys";
    return true;
#else
    qCWarning(lcUi) << "On-box remote input requires Linux";
    return false;
#endif
}

bool BoxRemote::openDevice(const QString &path, bool scanned)
{
#ifdef Q_OS_LINUX
    const int fd = ::open(QFile::encodeName(path).constData(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        if (!scanned || errno != ENOENT)
            qCWarning(lcUi) << "Cannot open input device" << path << std::strerror(errno);
        return false;
    }
    char name[128] = {};
    if (::ioctl(fd, EVIOCGNAME(sizeof(name) - 1), name) < 0)
        name[0] = 0;
    if (scanned) {
        unsigned char bits[kKeyMax / 8 + 1] = {};
        const int got = ::ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(bits)), bits);
        if (got <= 0 || !hasRemoteKeys(bits, got)) {
            qCDebug(lcUi) << "Input device without remote keys, left alone:" << path << name;
            ::close(fd);
            return false;
        }
    }
    if (::ioctl(fd, EVIOCGRAB, 1) < 0) {
        qCWarning(lcUi) << "Cannot grab input device exclusively:" << path << name << std::strerror(errno);
        ::close(fd);
        return false;
    }
    // Discard events queued during startup; held keys must not act on the new UI.
    input_event pending[32];
    while (::read(fd, pending, sizeof(pending)) > 0) {}
    Device device;
    device.fd = fd;
    device.path = path;
    device.notifier = new QSocketNotifier(fd, QSocketNotifier::Read, this);
    connect(device.notifier, &QSocketNotifier::activated, this, [this, fd] { readEvents(fd); });
    m_devices.append(device);
    qCInfo(lcUi) << "Remote device taken:" << path << name;
    return true;
#else
    Q_UNUSED(path);
    Q_UNUSED(scanned);
    return false;
#endif
}

void BoxRemote::close()
{
#ifdef Q_OS_LINUX
    const bool had = !m_devices.isEmpty();
    for (Device &d : m_devices) {
        // close() can run inside a notifier's own signal (failed -> backend): never delete it there
        d.notifier->setEnabled(false);
        d.notifier->deleteLater();
        ::ioctl(d.fd, EVIOCGRAB, 0);
        ::close(d.fd);
    }
    if (had)
        qCInfo(lcUi) << "Remote released";
#endif
    m_devices.clear();
    m_keys.clear();
}

// One device stopped (unplugged Bluetooth remote, read error, lost events): let it go. With none
// left the UI has no remote, so it says so and the backend gives control back to Enigma2.
void BoxRemote::dropDevice(int fd)
{
#ifdef Q_OS_LINUX
    for (int i = 0; i < m_devices.size(); ++i) {
        if (m_devices[i].fd != fd)
            continue;
        Device d = m_devices.takeAt(i);
        d.notifier->setEnabled(false);   // it is emitting right now
        d.notifier->deleteLater();
        ::ioctl(d.fd, EVIOCGRAB, 0);
        ::close(d.fd);
        qCWarning(lcUi) << "Remote device let go:" << d.path;
        break;
    }
    if (m_devices.isEmpty())
        emit failed();
#else
    Q_UNUSED(fd);
#endif
}

void BoxRemote::readEvents(int fd)
{
#ifdef Q_OS_LINUX
    input_event events[32];
    for (;;) {
        const ssize_t bytes = ::read(fd, events, sizeof(events));
        if (bytes < 0 && errno == EINTR)
            continue;
        if (bytes < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))
            return;
        if (bytes <= 0 || bytes % sizeof(input_event)) {
            qCWarning(lcUi) << "Remote input device disconnected or read failed";
            dropDevice(fd);
            return;
        }
        for (ssize_t i = 0; i < bytes / ssize_t(sizeof(input_event)); ++i) {
            const auto &event = events[i];
            if (event.type == EV_SYN && event.code == SYN_DROPPED) {
                qCWarning(lcUi) << "Remote event queue overflow";
                dropDevice(fd);
                return;
            }
            if (event.type != EV_KEY || event.value < 0 || event.value > 2)
                continue;
            const auto key = m_keys.constFind(event.code);
            if (key == m_keys.cend()) {
                if (event.value == 1)
                    qCDebug(lcUi) << "Unmapped Linux remote key" << event.code;
                continue;
            }
            QWindow *window = QGuiApplication::focusWindow();
            if (!window)
                continue;
            const QString text = key->unicode == 0xffff ? QString() : QString(QChar(key->unicode));
            // Post instead of sending inline: actions may close input or exit the application.
            QCoreApplication::postEvent(window, new QKeyEvent(
                event.value == 0 ? QEvent::KeyRelease : QEvent::KeyPress,
                key->qt, Qt::NoModifier, text, event.value == 2));
        }
    }
#else
    Q_UNUSED(fd);
#endif
}
