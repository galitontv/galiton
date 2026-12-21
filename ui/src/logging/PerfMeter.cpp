#include "logging/PerfMeter.h"

#include "logging/Log.h"

#include <QFile>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QScreen>

#ifdef Q_OS_WIN
#include <windows.h>
#include <psapi.h>
#endif

namespace {
constexpr qint64 kMs = 1000000;            // nanoseconds
// Gaps between two frames: under 100 ms the UI is animating (fps, slow frames); 100-500 ms is either
// a pause between key presses or a stall (the speed test's key times tell which); longer is idle.
constexpr qint64 kAnimatingNs = 100 * kMs;
constexpr qint64 kIdleNs = 500 * kMs;
constexpr int kLogEverySeconds = 5;
constexpr double kMiB = 1024.0 * 1024.0;

double ms(qint64 ns) { return double(ns) / kMs; }
QString oneDecimal(double value) { return QString::number(value, 'f', 1); }

// Box only: the HDMI output mode, e.g. "1080p50" (read-only, Enigma2 sets it)
QString videoMode()
{
    QFile file(QStringLiteral("/proc/stb/video/videomode"));
    if (!file.open(QIODevice::ReadOnly))
        return QString();
    return QString::fromLatin1(file.readAll()).trimmed();
}

#ifdef Q_OS_LINUX
// A "Name:   1234 kB" line of a /proc file, in MB (-1 when missing)
double procValueMb(const QString &path, const QByteArray &name)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return -1;
    const QList<QByteArray> lines = file.readAll().split('\n');
    for (const QByteArray &l : lines) {
        if (l.startsWith(name + ':')) {
            const QList<QByteArray> parts = l.mid(name.size() + 1).simplified().split(' ');
            return parts.isEmpty() ? -1 : parts.first().toDouble() / 1024.0;
        }
    }
    return -1;
}
#endif
}

void PerfMeter::Frames::add(const Frames &other)
{
    frames += other.frames;
    busyFrames += other.busyFrames;
    busyNs += other.busyNs;
    slow += other.slow;
    worstNs = qMax(worstNs, other.worstNs);
    gaps += other.gaps;
    longestGapNs = qMax(longestGapNs, other.longestGapNs);
    work += other.work;
    workNs += other.workNs;
    workMaxNs = qMax(workMaxNs, other.workMaxNs);
}

PerfMeter *PerfMeter::instance()
{
    static PerfMeter *meter = [] {
        auto *m = new PerfMeter;
        QQmlEngine::setObjectOwnership(m, QQmlEngine::CppOwnership);
        return m;
    }();
    return meter;
}

PerfMeter::PerfMeter(QObject *parent)
    : QObject(parent)
{
    m_clock.start();
    m_timer.setInterval(1000);
    connect(&m_timer, &QTimer::timeout, this, &PerfMeter::tick);
}

void PerfMeter::attach(QQuickWindow *window, const QSize &drawSize)
{
    if (!window || m_window)
        return;
    m_window = window;
    m_drawSize = drawSize;
    // Emitted on the drawing thread (threaded render loop) or the GUI thread (basic loop)
    connect(window, &QQuickWindow::beforeSynchronizing, this, &PerfMeter::syncStarted, Qt::DirectConnection);
    connect(window, &QQuickWindow::afterRendering, this, &PerfMeter::renderDone, Qt::DirectConnection);
    connect(window, &QQuickWindow::frameSwapped, this, &PerfMeter::frameSwapped, Qt::DirectConnection);
    if (!drawSize.isEmpty())
        qCInfo(lcPerf) << "Load test: the UI is drawn at" << drawSize << "into one picture, then shown on the screen";
    if (m_logging)
        setLogging(true);
}

void PerfMeter::setLogging(bool on)
{
    m_logging = on;
    if (!m_window)
        return;
    if (on || m_shown) {
        if (!m_timer.isActive()) {
            updateSlowLimit();
            take();   // start counting from now
            m_logFrames = Frames();
            m_logStartNs = m_clock.nsecsElapsed();
            m_ticks = 0;
            m_active = true;
            m_timer.start();
            qCInfo(lcPerf) << "Meter on: a line every" << kLogEverySeconds << "s";
        }
    } else {
        m_active = false;
        m_timer.stop();
    }
}

void PerfMeter::toggleShown()
{
    m_shown = !m_shown;
    emit shownChanged();
    qCInfo(lcPerf) << "Meter on screen:" << (m_shown ? "shown" : "hidden");
    // Showing it turns logging on; it stays on for this run (frames of the panel itself count too)
    setLogging(true);
    if (m_shown)
        tick();
}

void PerfMeter::syncStarted()
{
    if (!m_active)
        return;
    QMutexLocker lock(&m_mutex);
    m_syncNs = m_clock.nsecsElapsed();
}

void PerfMeter::renderDone()
{
    QMutexLocker lock(&m_mutex);
    if (m_syncNs == 0)
        return;
    const qint64 work = m_clock.nsecsElapsed() - m_syncNs;
    m_syncNs = 0;
    ++m_now.work;
    m_now.workNs += work;
    m_now.workMaxNs = qMax(m_now.workMaxNs, work);
}

void PerfMeter::frameSwapped()
{
    if (!m_active)
        return;
    const qint64 now = m_clock.nsecsElapsed();
    QMutexLocker lock(&m_mutex);
    ++m_now.frames;
    if (m_lastFrameNs > 0) {
        const qint64 gap = now - m_lastFrameNs;
        if (gap < kAnimatingNs) {
            ++m_now.busyFrames;
            m_now.busyNs += gap;
            m_now.worstNs = qMax(m_now.worstNs, gap);
            if (gap > m_slowNs.load())
                ++m_now.slow;
        } else if (gap < kIdleNs) {
            ++m_now.gaps;
            m_now.longestGapNs = qMax(m_now.longestGapNs, gap);
        }
    }
    m_lastFrameNs = now;
}

PerfMeter::Frames PerfMeter::take()
{
    QMutexLocker lock(&m_mutex);
    const Frames f = m_now;
    m_now = Frames();
    return f;
}

// Slow = later than 1.5 screen refreshes (30 ms at 50 Hz, 25 ms at 60 Hz): at least one refresh missed
void PerfMeter::updateSlowLimit()
{
    double hz = 0;
    const QRegularExpressionMatch m = QRegularExpression(QStringLiteral("[pi](\\d+)$")).match(videoMode());
    if (m.hasMatch())
        hz = m.captured(1).toDouble();
    if (hz <= 0 && m_window && m_window->screen())
        hz = m_window->screen()->refreshRate();
    if (hz <= 0)
        hz = 60;
    m_refreshHz = hz;
    m_slowNs.store(qint64(1.5e9 / hz));
}

PerfMeter::Memory PerfMeter::readMemory()
{
    Memory mem;
#if defined(Q_OS_LINUX)
    mem.uiMb = procValueMb(QStringLiteral("/proc/self/status"), "VmRSS");
    mem.peakMb = procValueMb(QStringLiteral("/proc/self/status"), "VmHWM");
    mem.freeMb = procValueMb(QStringLiteral("/proc/meminfo"), "MemAvailable");
#elif defined(Q_OS_WIN)
    PROCESS_MEMORY_COUNTERS counters {};
    if (K32GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters))) {
        mem.uiMb = counters.WorkingSetSize / kMiB;
        mem.peakMb = counters.PeakWorkingSetSize / kMiB;
    }
    MEMORYSTATUSEX status {};
    status.dwLength = sizeof(status);
    if (GlobalMemoryStatusEx(&status))
        mem.freeMb = status.ullAvailPhys / kMiB;
#endif
    return mem;
}

QString PerfMeter::line(const QString &what, const Frames &f, double seconds) const
{
    const Memory mem = readMemory();
    const QSize screen = m_window ? m_window->size() * m_window->devicePixelRatio() : QSize();
    const double fps = f.busyNs > 0 ? f.busyFrames * 1e9 / f.busyNs : 0;
    const double busy = seconds > 0 ? 100.0 * f.busyNs / (seconds * 1e9) : 0;
    QString text = QStringLiteral("%1: %2 s, %3 frames").arg(what, oneDecimal(seconds)).arg(f.frames);
    if (f.busyFrames > 0)
        text += QStringLiteral(", %1 fps while animating (%2% of the time), slowest %3 ms, slow %4 (over %5 ms at %6 Hz)")
                    .arg(oneDecimal(fps)).arg(qRound(busy)).arg(qRound(ms(f.worstNs))).arg(f.slow)
                    .arg(qRound(ms(m_slowNs.load()))).arg(m_refreshHz);
    if (f.gaps > 0)
        text += QStringLiteral(", gaps of 100-500 ms %1 (longest %2 ms)").arg(f.gaps).arg(qRound(ms(f.longestGapNs)));
    if (f.work > 0)
        text += QStringLiteral(", drawing work avg %1 ms max %2 ms").arg(oneDecimal(ms(f.workNs) / f.work))
                    .arg(qRound(ms(f.workMaxNs)));
    text += QStringLiteral("; UI memory %1 MB (peak %2), free %3 MB").arg(qRound(mem.uiMb)).arg(qRound(mem.peakMb))
                .arg(qRound(mem.freeMb));
    text += QStringLiteral("; screen buffer %1 MB each at %2x%3").arg(oneDecimal(screen.width() * screen.height() * 4 / kMiB))
                .arg(screen.width()).arg(screen.height());
    if (!m_drawSize.isEmpty())
        text += QStringLiteral(", load-test picture %1 MB at %2x%3")
                    .arg(oneDecimal(m_drawSize.width() * m_drawSize.height() * 4 / kMiB))
                    .arg(m_drawSize.width()).arg(m_drawSize.height());
    return text;
}

void PerfMeter::tick()
{
    updateSlowLimit();
    const Frames f = take();
    m_logFrames.add(f);
    if (!m_sectionLabel.isEmpty())
        m_section.add(f);

    if (m_logging && ++m_ticks >= kLogEverySeconds) {
        const qint64 now = m_clock.nsecsElapsed();
        qCInfo(lcPerf).noquote() << line(QStringLiteral("PERF meter ") + (m_screen.isEmpty() ? QStringLiteral("-") : m_screen),
                                         m_logFrames, (now - m_logStartNs) / 1e9);
        m_logFrames = Frames();
        m_logStartNs = now;
        m_ticks = 0;
    }

    if (m_shown) {
        const Memory mem = readMemory();
        const QSize screen = m_window ? m_window->size() * m_window->devicePixelRatio() : QSize();
        const QSize drawn = m_drawSize.isEmpty() ? screen : m_drawSize;
        QVariantMap s;
        s[QStringLiteral("frames")] = f.frames;
        s[QStringLiteral("fps")] = f.busyNs > 0 ? qRound(f.busyFrames * 1e9 / f.busyNs) : 0;
        s[QStringLiteral("slow")] = f.slow;
        s[QStringLiteral("worstMs")] = qRound(ms(f.worstNs));
        s[QStringLiteral("workMs")] = f.work > 0 ? oneDecimal(ms(f.workNs) / f.work) : QStringLiteral("0");
        s[QStringLiteral("uiMb")] = qRound(mem.uiMb);
        s[QStringLiteral("peakMb")] = qRound(mem.peakMb);
        s[QStringLiteral("freeMb")] = qRound(mem.freeMb);
        s[QStringLiteral("bufferMb")] = oneDecimal(screen.width() * screen.height() * 4 / kMiB);
        // kept left-to-right inside Arabic text (left-to-right isolate ... pop isolate)
        s[QStringLiteral("drawSize")] = QChar(0x2066) + QStringLiteral("%1×%2").arg(drawn.width()).arg(drawn.height()) + QChar(0x2069);
        s[QStringLiteral("hz")] = qRound(m_refreshHz);
        m_stats = s;
        emit statsChanged();
    }
}

void PerfMeter::begin(const QString &label)
{
    if (!m_active)
        return;
    m_section = take();   // frames before the step belong to the previous log period
    m_logFrames.add(m_section);
    m_section = Frames();
    m_sectionLabel = label;
    m_sectionStartNs = m_clock.nsecsElapsed();
}

void PerfMeter::end()
{
    if (m_sectionLabel.isEmpty())
        return;
    const Frames f = take();
    m_logFrames.add(f);
    m_section.add(f);
    qCInfo(lcPerf).noquote() << line(QStringLiteral("PERF frames ") + m_sectionLabel, m_section,
                                     (m_clock.nsecsElapsed() - m_sectionStartNs) / 1e9);
    m_sectionLabel.clear();
    m_section = Frames();
}
