#pragma once

#include <QElapsedTimer>
#include <QMutex>
#include <QObject>
#include <QPointer>
#include <QSize>
#include <QTimer>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

#include <atomic>

class QQmlEngine;
class QJSEngine;
class QQuickWindow;

// Developer performance meter: frames per second, slow frames, UI memory and graphics memory.
// - Logging: NONAMEOS_PERF_METER=1 (or "dev": {"perfMeter": true}) writes a "PERF meter" line to
//   the UI log every 5 s. The speed test (components/PerfRun.qml) adds one line per step.
// - On screen: developer key F10 on the PC, SIGUSR2 on the box (bridge/tools/tv_perf.py); showing
//   it also turns logging on. Viewers never see it: no remote button reaches it.
// Graphics memory is counted, not read: the Vu+ driver reports no heap use, so only the screen
// buffers (and the load-test picture) are known; textures are not included.
class PerfMeter : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(bool shown READ shown NOTIFY shownChanged)
    Q_PROPERTY(QVariantMap stats READ stats NOTIFY statsChanged)

public:
    static PerfMeter *instance();
    static PerfMeter *create(QQmlEngine *, QJSEngine *) { return instance(); }

    // main.cpp: the window to measure, and the size the UI is drawn at (load test, else empty)
    void attach(QQuickWindow *window, const QSize &drawSize);
    void setLogging(bool on);

    bool shown() const { return m_shown; }
    QVariantMap stats() const { return m_stats; }

    // Developer key / signal: on-screen meter on or off (on also turns logging on)
    Q_INVOKABLE void toggleShown();
    // Speed test: frames of one step; end() writes them to the log
    Q_INVOKABLE void begin(const QString &label);
    Q_INVOKABLE void end();
    // Main: the screen open now, named in the log lines
    Q_INVOKABLE void setScreen(const QString &name) { m_screen = name; }

signals:
    void shownChanged();
    void statsChanged();

private:
    explicit PerfMeter(QObject *parent = nullptr);

    // Frames counted on the drawing thread; added up on the GUI thread
    struct Frames {
        qint64 frames = 0;        // frames drawn
        qint64 busyFrames = 0;    // frames less than 100 ms after the one before (animating)
        qint64 busyNs = 0;        // time between those frames
        qint64 slow = 0;          // frames later than 1.5 screen refreshes
        qint64 worstNs = 0;       // longest time between two frames while animating
        qint64 gaps = 0;          // gaps of 100-500 ms: a pause between key presses, or a stall
        qint64 longestGapNs = 0;
        qint64 work = 0;          // frames with a measured drawing time
        qint64 workNs = 0;        // drawing work on the drawing thread (without waiting for the screen)
        qint64 workMaxNs = 0;
        void add(const Frames &other);
    };
    struct Memory {
        double uiMb = -1, peakMb = -1, freeMb = -1;
    };

    void frameSwapped();      // drawing thread
    void syncStarted();       // drawing thread
    void renderDone();        // drawing thread
    void tick();              // GUI thread, every second
    Frames take();            // drawing-thread counts so far, reset
    void updateSlowLimit();
    QString line(const QString &what, const Frames &f, double seconds) const;
    static Memory readMemory();

    QPointer<QQuickWindow> m_window;
    QSize m_drawSize;
    bool m_logging = false;
    bool m_shown = false;
    QString m_screen;
    QVariantMap m_stats;

    QTimer m_timer;
    QElapsedTimer m_clock;     // shared by both threads (monotonic)
    QMutex m_mutex;            // guards m_now, m_lastFrameNs, m_syncNs
    Frames m_now;
    qint64 m_lastFrameNs = 0;
    qint64 m_syncNs = 0;
    std::atomic<qint64> m_slowNs {30000000};   // 1.5 refreshes; set from the screen's rate
    std::atomic<bool> m_active {false};        // counting (the drawing thread reads it)

    Frames m_logFrames;        // since the last log line
    qint64 m_logStartNs = 0;
    int m_ticks = 0;
    Frames m_section;          // speed test step
    QString m_sectionLabel;
    qint64 m_sectionStartNs = 0;
    double m_refreshHz = 0;
};
