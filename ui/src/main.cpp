#include <QDir>
#include <QFile>
#include <QFileInfo>

#include <QFontDatabase>
#include <QGuiApplication>
#include <QImage>
#include <QPainter>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#ifdef QT_QML_DEBUG
#include <QQmlDebuggingEnabler>
#endif
#include <QQuickWindow>
#include <QSurfaceFormat>

#ifdef Q_OS_LINUX
#include <QSocketNotifier>
#include <cerrno>
#include <csignal>
#include <fcntl.h>
#include <unistd.h>
#endif

#include "backend/AppIconImages.h"
#include "backend/StoreImages.h"
#include "backend/PiconImages.h"
#include "backend/StepAside.h"
#include "backend/BridgeBackend.h"
#include "backend/FakeBackend.h"
#include "backend/OpenWebifBackend.h"
#include "design/JsonFile.h"
#include "dev/TestScreens.h"
#include "design/Skin.h"
#include "design/Styles.h"
#include "logging/Log.h"
#include "logging/PerfMeter.h"
#include "settings/Settings.h"

namespace {
#ifdef Q_OS_LINUX
volatile sig_atomic_t quitSignalFd = -1;

void requestQuit(int)
{
    // A signal handler may only call async-signal-safe functions, never Qt.
    const int savedErrno = errno;
    const char value = 1;
    const int fd = quitSignalFd;
    if (fd >= 0)
        (void)::write(fd, &value, 1);
    errno = savedErrno;
}

bool installQuitSignals(QCoreApplication &app)
{
    int pipeFds[2];
    if (::pipe2(pipeFds, O_NONBLOCK | O_CLOEXEC) < 0)
        return false;
    struct sigaction action {}, oldTerm {}, oldInt {};
    action.sa_handler = requestQuit;
    ::sigemptyset(&action.sa_mask);
    quitSignalFd = pipeFds[1];
    if (::sigaction(SIGTERM, &action, &oldTerm) < 0) {
        quitSignalFd = -1;
        ::close(pipeFds[0]);
        ::close(pipeFds[1]);
        return false;
    }
    if (::sigaction(SIGINT, &action, &oldInt) < 0) {
        ::sigaction(SIGTERM, &oldTerm, nullptr);
        quitSignalFd = -1;
        ::close(pipeFds[0]);
        ::close(pipeFds[1]);
        return false;
    }
    auto *notifier = new QSocketNotifier(pipeFds[0], QSocketNotifier::Read, &app);
    QObject::connect(notifier, &QSocketNotifier::activated, &app, [&app, fd = pipeFds[0]] {
        char bytes[32];
        while (::read(fd, bytes, sizeof(bytes)) > 0) {}
        app.quit();
    });
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &app,
                     [notifier, readFd = pipeFds[0], writeFd = pipeFds[1], oldTerm, oldInt] {
        notifier->setEnabled(false);
        quitSignalFd = -1;
        ::sigaction(SIGTERM, &oldTerm, nullptr);
        ::sigaction(SIGINT, &oldInt, nullptr);
        ::close(readFd);
        ::close(writeFd);
    });
    return true;
}

// Screenshot on request: bridge/tools/tv_shot.py sends SIGUSR1, the UI saves its own
// drawing layer (the video plane below is not included) to /tmp/nonameos-shot.png.
// Beta debug page (bridge debugpage.py, docs/DECISIONS.md "Beta debug toolbox"): when the bridge has
// left the video picture at shotVideoPath first, the UI draws its own layer over it and saves one
// JPEG at shotFullPath instead (the video file is removed). Fixed paths only, nothing read from it
// but the picture.
volatile sig_atomic_t shotSignalFd = -1;
constexpr auto shotPath = "/tmp/nonameos-shot.png";
constexpr auto shotVideoPath = "/tmp/nonameos-shot-video.jpg";
constexpr auto shotFullPath = "/tmp/nonameos-shot-full.jpg";

// The drawing layer as the TV shows it: at Sharp (1920x1620) and Sharpest (2560x2160) the layer holds the
// picture squeezed sideways (the box stretches it to 16:9), so such a screenshot is put back to 1920x1080.
QImage tvShaped(const QImage &layer)
{
    if (layer.isNull() || layer.width() * 9 == layer.height() * 16)
        return layer;
    QImage out = layer.scaled(1920, 1080, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    out.setDevicePixelRatio(1);
    return out;
}

bool saveFullShot(const QImage &ui)
{
    QImage video(QString::fromLatin1(shotVideoPath));
    QFile::remove(QString::fromLatin1(shotVideoPath));
    QImage out(ui.size(), QImage::Format_RGB32);
    out.fill(Qt::black);
    QPainter painter(&out);
    if (!video.isNull())
        painter.drawImage(out.rect(), video);
    painter.drawImage(0, 0, ui);
    painter.end();
    const QString tmp = QString::fromLatin1(shotFullPath) + QStringLiteral(".part");
    return out.save(tmp, "JPG", 88) && ::rename(tmp.toLocal8Bit().constData(), shotFullPath) == 0;
}

void requestShot(int)
{
    const int savedErrno = errno;
    const char value = 1;
    const int fd = shotSignalFd;
    if (fd >= 0)
        (void)::write(fd, &value, 1);
    errno = savedErrno;
}

void installShotSignal(QCoreApplication &app, QQmlApplicationEngine &engine)
{
    int pipeFds[2];
    if (::pipe2(pipeFds, O_NONBLOCK | O_CLOEXEC) < 0)
        return;
    struct sigaction action {};
    action.sa_handler = requestShot;
    ::sigemptyset(&action.sa_mask);
    shotSignalFd = pipeFds[1];
    if (::sigaction(SIGUSR1, &action, nullptr) < 0) {
        shotSignalFd = -1;
        ::close(pipeFds[0]);
        ::close(pipeFds[1]);
        qCWarning(lcApp) << "Screenshots on request not available";
        return;
    }
    auto *notifier = new QSocketNotifier(pipeFds[0], QSocketNotifier::Read, &app);
    QObject::connect(notifier, &QSocketNotifier::activated, &app, [&engine, fd = pipeFds[0]] {
        char bytes[32];
        while (::read(fd, bytes, sizeof(bytes)) > 0) {}
        const auto roots = engine.rootObjects();
        auto *window = roots.isEmpty() ? nullptr : qobject_cast<QQuickWindow *>(roots.first());
        if (!window) {
            qCWarning(lcApp) << "Screenshot: no window";
            return;
        }
        if (QFileInfo::exists(QString::fromLatin1(shotVideoPath))) {
            if (saveFullShot(tvShaped(window->grabWindow())))
                qCInfo(lcApp) << "Screenshot with the TV picture saved:" << shotFullPath;
            else
                qCWarning(lcApp) << "Screenshot with the TV picture failed";
            return;
        }
        const QString tmp = QString::fromLatin1(shotPath) + QStringLiteral(".part");
        // written under another name first, so the PC never fetches half a file
        if (tvShaped(window->grabWindow()).save(tmp, "PNG") && ::rename(tmp.toLocal8Bit().constData(), shotPath) == 0)
            qCInfo(lcApp) << "Screenshot saved:" << shotPath;
        else
            qCWarning(lcApp) << "Screenshot failed";
    });
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &app, [notifier] {
        notifier->setEnabled(false);
        shotSignalFd = -1;
        ::signal(SIGUSR1, SIG_IGN);
    });
}

// Performance meter on screen on request: bridge/tools/tv_perf.py sends SIGUSR2 (the box's remote
// has no developer key, and the kernel drops key codes the remote does not have).
volatile sig_atomic_t perfSignalFd = -1;

void requestPerf(int)
{
    const int savedErrno = errno;
    const char value = 1;
    const int fd = perfSignalFd;
    if (fd >= 0)
        (void)::write(fd, &value, 1);
    errno = savedErrno;
}

void installPerfSignal(QCoreApplication &app)
{
    int pipeFds[2];
    if (::pipe2(pipeFds, O_NONBLOCK | O_CLOEXEC) < 0)
        return;
    struct sigaction action {};
    action.sa_handler = requestPerf;
    ::sigemptyset(&action.sa_mask);
    perfSignalFd = pipeFds[1];
    if (::sigaction(SIGUSR2, &action, nullptr) < 0) {
        perfSignalFd = -1;
        ::close(pipeFds[0]);
        ::close(pipeFds[1]);
        qCWarning(lcApp) << "Performance meter on request not available";
        return;
    }
    auto *notifier = new QSocketNotifier(pipeFds[0], QSocketNotifier::Read, &app);
    QObject::connect(notifier, &QSocketNotifier::activated, &app, [fd = pipeFds[0]] {
        char bytes[32];
        while (::read(fd, bytes, sizeof(bytes)) > 0) {}
        PerfMeter::instance()->toggleShown();
    });
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &app, [notifier] {
        notifier->setEnabled(false);
        perfSignalFd = -1;
        ::signal(SIGUSR2, SIG_IGN);
    });
}
#endif

// NONAMEOS_RENDER_SIZE=2560x1440: load test, the UI is drawn at that size into one picture
// (Main.qml), so the graphics chip does the work of a bigger UI while the screen stays as it is.
QSize renderTestSize()
{
    const QStringList parts = qEnvironmentVariable("NONAMEOS_RENDER_SIZE").split(QLatin1Char('x'));
    if (parts.size() != 2)
        return QSize();
    const QSize size(parts.at(0).toInt(), parts.at(1).toInt());
    if (size.width() < 320 || size.height() < 180 || size.width() > 3840 || size.height() > 2160) {
        qCWarning(lcApp) << "NONAMEOS_RENDER_SIZE ignored (320x180 to 3840x2160):" << parts.join(QLatin1Char('x'));
        return QSize();
    }
    return size;
}

// Interface sharpness (Settings -> Picture & sound): the box setting "uiResolution" picks the size the UI is
// drawn at on a 2160p output; the box then enlarges it to the TV. Decided here, before Qt starts, because the
// window size and scale factor are read when QGuiApplication is built.
// Two graphics families (DECISIONS "Interface sharpness", "... WQHD on the Trio" 9 Dec, "... five choices" 10 Dec):
//   Broadcom (Zero 4K): Full HD or WQHD, our own connector makes the 2560x1440 window (EGLFS_BROADCOM_SIZE).
//   Mali (Trio 4K): Qt draws straight into the screen layer /dev/fb0, so the layer itself is resized here,
//   only with the image's patched screen driver (marker file from the driver package, holding the largest
//   size). The box's enlarger steps the text of layers wider than 1920 unless the height is not enlarged
//   (owner's TV photos, 10 Dec), hence the "tall" sizes: drawn at layer height / 1080, then squeezed
//   sideways (Main.qml) with distance-field letters, which stay sharp when squeezed.
//   A Full HD start puts the layer back to 1920x1080 if an earlier run left it bigger.
//   HUMAN REVIEW (graphics).
struct UiResolution {
    bool possible = false;    // the choice can be offered (graphics chip on the box, or the PC test)
    bool anyOutput = false;   // PC test (NONAMEOS_FAKE_4K=1): offered whatever the fake output is
    QString mode = QStringLiteral("fhd");
    QStringList choices { QStringLiteral("fhd") };   // offered on this box, in Settings' order
    bool stretch = false;     // layer not 16:9: Main.qml squeezes the canvas sideways
    bool trial = false;       // a sharper start not confirmed yet: Main asks "Keep?"
    bool driverPatched = false;   // the image's patched screen driver is on this box: About -> Licenses says so
    QString note;             // for the log, once logging runs
};

// The sizes, in Settings' order. Owner, 11 Dec (DECISIONS "Interface sharpness"): Sharp+ (1920x1920) dropped,
// no gain over Sharp; WQHD stays on the Trio for beta 1 with the chip's known small steps (as in OpenATV).
// A saved size that is no longer here starts in Full HD.
struct SharpnessMode {
    const char *key;
    int width;
    int height;
    bool maliOnly;   // a layer that is not 16:9: only on the Trio's patched screen layer
};
const SharpnessMode kSharpnessModes[] = {
    { "fhd", 1920, 1080, false },
    { "s1620", 1920, 1620, true },
    { "wqhd", 2560, 1440, false },
    { "s2160", 2560, 2160, true },   // the chip draws about 34 frames a second at this size (journal 10 Dec)
};

// Installed by the Trio's driver package only when its screen driver was patched; holds the largest size
// ("2560x2160"; the first WQHD driver package wrote "2560x1440")
const char *const kWqhdLayerMarker = "/usr/share/nonameos/screen-wqhd";

QSize markerMaxSize()
{
    QFile marker(QString::fromLatin1(kWqhdLayerMarker));
    const QList<QByteArray> parts = marker.open(QIODevice::ReadOnly) ? marker.readAll().trimmed().split('x') : QList<QByteArray>();
    const QSize size = parts.size() == 2 ? QSize(parts.at(0).toInt(), parts.at(1).toInt()) : QSize();
    return size.width() >= 1920 && size.height() >= 1080 ? size : QSize(2560, 1440);
}

// The output's refresh rate from /proc/stb/video/videomode: "2160p" alone is 60 Hz, "2160p50" 50 Hz.
// Sharpest (2560x2160) is clean up to 50 Hz only (owner's TV check on the Trio, 11 Dec).
bool sharpestRateTooHigh(const QByteArray &output)
{
    const QByteArray rate = output.mid(output.indexOf('p') + 1);
    return rate.isEmpty() || rate.toInt() > 50;
}

UiResolution chooseUiResolution()
{
    UiResolution r;
    // Whatever the size chosen or the drawing path: the marker exists only when the driver was patched
    r.driverPatched = QFile::exists(QString::fromLatin1(kWqhdLayerMarker));
    const QByteArray integration = qgetenv("QT_QPA_EGLFS_INTEGRATION");
    const bool broadcom = integration == "eglfs_broadcom";
    const bool mali = integration == "eglfs_mali";
    if (!broadcom && !mali) {
        // PC test: NONAMEOS_FAKE_4K=1 offers every choice, =2 also shows the "Keep?" layer (nothing restarts)
        const int fake = qEnvironmentVariableIntValue("NONAMEOS_FAKE_4K");
        r.possible = r.anyOutput = r.driverPatched = fake >= 1;
        if (r.possible) {
            r.choices.clear();
            for (const SharpnessMode &m : kSharpnessModes)
                r.choices << QString::fromLatin1(m.key);
        }
        r.trial = fake == 2;
        r.note = QStringLiteral("Full HD (no box graphics chip: PC or software drawing)");
        return r;
    }
    // Test tools (tv_perf.py --real, wqhd_try.py, hand starts) set the size themselves: keep theirs, offer nothing
    if (qEnvironmentVariableIsSet("EGLFS_BROADCOM_SIZE") || qEnvironmentVariableIsSet("QT_SCALE_FACTOR")) {
        r.note = QStringLiteral("size set by a test tool (EGLFS_BROADCOM_SIZE / QT_SCALE_FACTOR)");
        return r;
    }
    // Mali: a Full HD start makes sure the layer is 1920x1080 (an earlier sharper run may have left it bigger)
    const auto fullHd = [&r, mali](const QString &note) {
        r.mode = QStringLiteral("fhd");
        r.stretch = false;
        r.note = note;
        if (mali) {
            const QSize layer = StepAside::layerSize();
            if (layer.width() > 1920 || layer.height() > 1080) {
                const bool back = StepAside::setLayerSize(1920, 1080);
                r.note += back ? QStringLiteral("; screen layer put back to 1920x1080")
                               : QStringLiteral("; screen layer NOT put back to 1920x1080");
            }
        }
        return r;
    };
    if (mali && !QFile::exists(QString::fromLatin1(kWqhdLayerMarker)))
        return fullHd(QStringLiteral("Full HD (this box's screen driver allows 1920x1080 only)"));
    const QSize most = mali ? markerMaxSize() : QSize(2560, 1440);
    for (const SharpnessMode &m : kSharpnessModes) {
        if (m.key != QLatin1String("fhd") && (!m.maliOnly || mali) && m.width <= most.width() && m.height <= most.height())
            r.choices << QString::fromLatin1(m.key);
    }
    r.possible = true;
    Settings settings;   // the same settings.json the QML Settings reads later
    const QString chosen = settings.deviceValue(QStringLiteral("uiResolution")).toString();
    const SharpnessMode *mode = nullptr;
    for (const SharpnessMode &m : kSharpnessModes) {
        if (chosen == QLatin1String(m.key))
            mode = &m;
    }
    if (!mode && !chosen.isEmpty())
        return fullHd(QStringLiteral("Full HD: %1 is no longer offered").arg(chosen));
    if (!mode || chosen == QLatin1String("fhd"))
        return fullHd(QStringLiteral("Full HD (chosen)"));
    if (!r.choices.contains(chosen))
        return fullHd(QStringLiteral("Full HD: %1 is chosen but not offered on this box").arg(chosen));
    QFile modeFile(QStringLiteral("/proc/stb/video/videomode"));
    const QByteArray output = modeFile.open(QIODevice::ReadOnly) ? modeFile.readAll().trimmed() : QByteArray();
    if (!output.startsWith("2160"))
        return fullHd(QStringLiteral("Full HD: %1 is chosen but needs a 2160p output, the output is %2")
                          .arg(chosen, QString::fromLatin1(output)));
    // Sharpest on the Trio stripes above 50 Hz (owner's TV check, 11 Dec: "2160p" = 60 Hz striped, 2160p50
    // clean; the other sizes are clean at 60 Hz). Settings switches to 50 Hz when Sharpest is chosen; if the
    // rate is higher later, this start uses WQHD instead (the choice is kept for the next 50 Hz start).
    QString fallbackNote;
    if (chosen == QLatin1String("s2160") && sharpestRateTooHigh(output) && r.choices.contains(QStringLiteral("wqhd"))) {
        fallbackNote = QStringLiteral(" (Sharpest needs 50 Hz, the output is %1)").arg(QString::fromLatin1(output));
        for (const SharpnessMode &m : kSharpnessModes) {
            if (QLatin1String(m.key) == QLatin1String("wqhd"))
                mode = &m;
        }
    }
    // Safety: a sharper start must be confirmed (Keep). If the last one never was (crash, freeze, no
    // picture, UI stopped), this start goes back to Full HD by itself.
    const bool confirmed = settings.deviceValue(QStringLiteral("uiResolutionConfirmed")).toBool();
    if (!confirmed && settings.deviceValue(QStringLiteral("uiResolutionTrial")).toBool()) {
        settings.setDeviceValue(QStringLiteral("uiResolution"), QStringLiteral("fhd"));
        settings.setDeviceValue(QStringLiteral("uiResolutionTrial"), false);
        return fullHd(QStringLiteral("Full HD: the last %1 start was never confirmed, back to Full HD").arg(chosen));
    }
    if (mali && !StepAside::setLayerSize(mode->width, mode->height)) {
        // The choice is kept; nothing to confirm, as this start is Full HD
        StepAside::setLayerSize(1920, 1080);
        return fullHd(QStringLiteral("Full HD: the screen driver refused %1x%2").arg(mode->width).arg(mode->height));
    }
    if (!confirmed) {
        settings.setDeviceValue(QStringLiteral("uiResolutionTrial"), true);
        r.trial = true;
    }
    const QByteArray width = QByteArray::number(mode->width);
    const QByteArray height = QByteArray::number(mode->height);
    if (broadcom) {
        qputenv("EGLFS_BROADCOM_SIZE", width + 'x' + height);
    } else {
        qputenv("QT_QPA_EGLFS_WIDTH", width);
        qputenv("QT_QPA_EGLFS_HEIGHT", height);
    }
    // Letters are made at the layer's height; a layer that is not 16:9 is squeezed sideways in Main.qml
    qputenv("QT_SCALE_FACTOR", QByteArray::number(mode->height / 1080.0, 'f', 6));
    r.stretch = mode->width * 1080 != mode->height * 1920;
    if (r.stretch) {
        // Plain glyph textures turn soft when squeezed; distance-field letters stay sharp. Off elsewhere
        // because of the Vu+ (Zero 4K) driver (nonameos-try); the stretched sizes exist on the Trio's Mali only.
        qunsetenv("QML_DISABLE_DISTANCEFIELD");
    }
    if (mode->height >= 2160) {
        // Frames take about 30 ms at this size: animations keep their real length instead of slowing down
        qputenv("QSG_USE_SIMPLE_ANIMATION_DRIVER", "1");
    }
    r.mode = QString::fromLatin1(mode->key);
    r.note = QStringLiteral("%1 %2x%3 for output %4%5%6").arg(r.mode).arg(mode->width).arg(mode->height)
                 .arg(QString::fromLatin1(output), mali ? QStringLiteral(" (screen layer resized)") : QString(),
                      r.trial ? QStringLiteral(", on trial") : QString()) + fallbackNote;
    return r;
}

// config.local.json sits at the repository root, a few folders above the
// built app. NONAMEOS_CONFIG can point somewhere else.
QString findLocalConfig()
{
    const QString fromEnv = qEnvironmentVariable("NONAMEOS_CONFIG");
    if (!fromEnv.isEmpty())
        return fromEnv;
    QDir dir(QCoreApplication::applicationDirPath());
    do {
        if (dir.exists(QStringLiteral("config.local.json")))
            return dir.filePath(QStringLiteral("config.local.json"));
    } while (dir.cdUp());
    return QString();
}

// SECURITY-CRITICAL: reads the bridge token. Needs human review.
// On the PC the token sits in config.local.json (bridge/tools/use_bridge.py puts it
// there); on the box the UI reads the bridge's own token file. Never logged.
Backend *makeBridgeBackend(const QVariantMap &bridge, const QVariantMap &box, const QVariantMap &dev,
                           const QString &host, QObject *parent)
{
    BridgeBackend::Config bridgeConfig;
    bridgeConfig.host = host;
    bridgeConfig.port = bridge.value(QStringLiteral("port"), 8765).toInt();
    bridgeConfig.streamPort = box.value(QStringLiteral("streamPort"), 8001).toInt();
    bridgeConfig.onBox = box.value(QStringLiteral("onBox"), false).toBool();
    bridgeConfig.allowSecondStream = dev.value(QStringLiteral("allowSecondStream"), false).toBool();
    bridgeConfig.token = bridge.value(QStringLiteral("token")).toString().trimmed();
    if (bridgeConfig.token.isEmpty()) {
        QFile file(QStringLiteral("/etc/enigma2/nonameos/token"));
        if (file.open(QIODevice::ReadOnly))
            bridgeConfig.token = QString::fromLatin1(file.readAll()).trimmed();
        else
            qCWarning(lcBackend) << "No bridge token in config.local.json or on this box";
    }
    return new BridgeBackend(bridgeConfig, parent);
}

// Speed tests: much more fake data ("dev": {"fakeLarge": true}, or NONAMEOS_FAKE_LARGE=1 on the box)
bool fakeLarge(const QVariantMap &dev)
{
    return dev.value(QStringLiteral("fakeLarge"), false).toBool() || qEnvironmentVariableIntValue("NONAMEOS_FAKE_LARGE") == 1;
}

Backend *chooseBackend(QObject *parent)
{
    const QString path = findLocalConfig();
    if (path.isEmpty()) {
        qCInfo(lcBackend) << "No config.local.json found, using fake data";
        return new FakeBackend(fakeLarge(QVariantMap()), parent);
    }
    qCInfo(lcBackend) << "Config:" << QFileInfo(path).absoluteFilePath();
    const QVariantMap config = JsonFile::load(path);
    const QVariantMap box = config.value(QStringLiteral("box")).toMap();
    const bool useFake = config.value(QStringLiteral("dev")).toMap()
                             .value(QStringLiteral("useFakeData"), true).toBool();
    // A box address picked in Settings wins over the one in config.local.json.
    const QString savedHost = Settings().deviceValue(QStringLiteral("boxHost")).toString();
    const QString host = savedHost.isEmpty() ? box.value(QStringLiteral("host")).toString() : savedHost;
    if (!savedHost.isEmpty())
        qCInfo(lcBackend) << "Box address from Settings:" << savedHost;
    if (useFake || host.isEmpty()) {
        qCInfo(lcBackend) << "useFakeData is on (or no box host), using fake data";
        return new FakeBackend(fakeLarge(config.value(QStringLiteral("dev")).toMap()), parent);
    }
    const QVariantMap bridge = config.value(QStringLiteral("bridge")).toMap();
    if (bridge.value(QStringLiteral("enabled"), false).toBool())
        return makeBridgeBackend(bridge, box, config.value(QStringLiteral("dev")).toMap(), host, parent);
    OpenWebifBackend::Config boxConfig;
    boxConfig.host = host;
    boxConfig.webifPort = box.value(QStringLiteral("webifPort"), 80).toInt();
    boxConfig.streamPort = box.value(QStringLiteral("streamPort"), 8001).toInt();
    boxConfig.username = box.value(QStringLiteral("username")).toString();
    boxConfig.password = box.value(QStringLiteral("password")).toString();
    boxConfig.onBox = box.value(QStringLiteral("onBox"), false).toBool();
    return new OpenWebifBackend(boxConfig, parent);
}
}

int main(int argc, char *argv[])
{
#ifdef QT_QML_DEBUG
    QQmlDebuggingEnabler::enableDebugging(true);
#endif
    // Names first: the settings file path depends on them, and chooseUiResolution() reads it
    QGuiApplication::setOrganizationName(QStringLiteral("NoNameOS"));
    QGuiApplication::setApplicationName(QStringLiteral("nonameos"));
    const UiResolution uiResolution = chooseUiResolution();
    QGuiApplication app(argc, argv);
#ifdef QT_QML_DEBUG
    // Test build with NONAMEOS_QML_DEBUG (CMakeLists.txt): NONAMEOS_QML_PROFILE_PORT=3768 opens the port
    // for Qt's qmlprofiler and waits until it connects, so the trace covers the whole run.
    if (const int port = qEnvironmentVariableIntValue("NONAMEOS_QML_PROFILE_PORT"); port > 0)
        QQmlDebuggingEnabler::startTcpDebugServer(port, QQmlDebuggingEnabler::WaitForClient);
#endif
    QGuiApplication::setOrganizationName(QStringLiteral("NoNameOS"));
    QGuiApplication::setApplicationName(QStringLiteral("nonameos"));
    QGuiApplication::setApplicationVersion(QStringLiteral(PROJECT_VERSION_STRING));

    Log::init();
    qCInfo(lcApp) << "Starting NoNameOS UI" << QGuiApplication::applicationVersion()
                  << "with Qt" << qVersion();
    qCInfo(lcApp) << "Log file:" << Log::filePath();
    qCInfo(lcApp).noquote() << "Interface sharpness:" << uiResolution.note;

    const int fontId = QFontDatabase::addApplicationFont(QStringLiteral(":/assets/fonts/ReadexPro-Variable.ttf"));
    if (fontId < 0)
        qCWarning(lcApp) << "Readex Pro font failed to load, using system font";
    else
        qCInfo(lcApp) << "Font loaded:" << QFontDatabase::applicationFontFamilies(fontId);

    // Readex Pro has Latin and Arabic only. Channel names also hold Cyrillic, Greek and
    // symbols such as Ⓜ and Ⓢ, which showed as empty boxes on the box (it has no font
    // fallback service). DejaVu Sans is already part of the OpenPLi image, so we borrow it
    // as fallback without bundling a font. On the PC the system already falls back.
    const QString fallbackFile = QStringLiteral("/usr/share/fonts/DejaVuSans.ttf");
    if (QFile::exists(fallbackFile)) {
        const int fallbackId = QFontDatabase::addApplicationFont(fallbackFile);
        const QStringList families = QFontDatabase::applicationFontFamilies(fallbackId);
        if (!families.isEmpty()) {
            // Symbols (Ⓜ, Ⓢ) count as the "Common" script; plain substitution is not used
            // for missing glyphs on the box, script fallbacks are.
            for (const QChar::Script script : {QChar::Script_Common, QChar::Script_Latin,
                                               QChar::Script_Cyrillic, QChar::Script_Greek})
                QFontDatabase::addApplicationFallbackFontFamily(script, families.first());
            qCInfo(lcApp) << "Fallback font for missing characters:" << families.first();
        }
    }

    // Screens reach the box only through "Backend".
    Backend *backend = chooseBackend(&app);
    if (backend->onBox()) {
        // See-through pixels need an alpha channel, so the video layer shows below the UI.
        QSurfaceFormat format = QSurfaceFormat::defaultFormat();
        format.setAlphaBufferSize(8);
        QSurfaceFormat::setDefaultFormat(format);
    }
    qCInfo(lcBackend) << "Using backend:" << backend->kind();
    Backend::setInstance(backend);

#ifdef Q_OS_LINUX
    // ui_try.py stop sends SIGTERM. Turn it into a normal Qt quit so shutdown
    // releases EVIOCGRAB before the bridge restores Enigma2's input.
    if (backend->onBox() && !installQuitSignals(app)) {
        qCCritical(lcApp) << "Cannot install clean stop handling";
        backend->shutdown();
        return 42;
    }
#endif

    QQmlApplicationEngine engine;
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app, [] {
        qCCritical(lcApp) << "Main screen failed to load";
        QCoreApplication::exit(1);
    }, Qt::QueuedConnection);
    // Style packages (SECURITY-CRITICAL, human review): infobar styles from the store, read when QML first uses Styles
    {
        const QString version = QStringLiteral(PROJECT_VERSION_STRING);
        const int at = version.lastIndexOf(QStringLiteral("-r"));
        Styles::configure(Styles::defaultFolder(backend->onBox()), backend->onBox(), at < 0 ? 0 : version.mid(at + 2).toInt());
        Skin::setUiRevision(at < 0 ? 0 : version.mid(at + 2).toInt());   // themes that need a newer interface
    }
    // Test screens (SECURITY-CRITICAL, human review): screen files from a folder replace the built-in ones
    const QString testScreensFolder = TestScreens::folder(backend->onBox());
    TestScreens *testScreens = testScreensFolder.isEmpty() ? nullptr : new TestScreens(testScreensFolder, backend->onBox());
    if (testScreens)
        engine.addUrlInterceptor(testScreens);
    engine.rootContext()->setContextProperty(QStringLiteral("testScreens"), testScreens != nullptr);
    if (testScreens)   // a tile pack can be tried the same way (DECISIONS "Plugin tile pictures: one pack")
        backend->setTileFolder(testScreensFolder + QStringLiteral("/tiles"));
#ifdef NONAMEOS_SOURCE_TILES
    else if (!backend->onBox())   // PC: the pack in the repository
        backend->setTileFolder(QStringLiteral(NONAMEOS_SOURCE_TILES));
#endif
    engine.addImageProvider(QStringLiteral("picon"), PiconImages::instance());
    engine.addImageProvider(QStringLiteral("appicon"), AppIconImages::instance());
    engine.addImageProvider(QStringLiteral("storeart"), StoreImages::instance());
    // NONAMEOS_PERF=1: Main runs the speed test (components/PerfRun.qml), logs the times and quits
    engine.rootContext()->setContextProperty(QStringLiteral("perfRun"), qEnvironmentVariableIntValue("NONAMEOS_PERF") == 1);
    // Bug 4: off in the forum beta image (no public feed yet); the image recipe decides
    engine.rootContext()->setContextProperty(QStringLiteral("softwareUpdateShown"), bool(NONAMEOS_SOFTWARE_UPDATE));
    // NONAMEOS_SHOTS=<folder>: Main walks through every screen and saves pictures there (components/ScreenTour.qml)
    engine.rootContext()->setContextProperty(QStringLiteral("shotsFolder"), qEnvironmentVariable("NONAMEOS_SHOTS"));
    // NONAMEOS_SHOTS_PART=iptv: only the IPTV screens (quicker while working on them)
    engine.rootContext()->setContextProperty(QStringLiteral("shotsPart"), qEnvironmentVariable("NONAMEOS_SHOTS_PART"));
    const QSize renderTest = renderTestSize();
    engine.rootContext()->setContextProperty(QStringLiteral("renderTest"), renderTest);
    engine.rootContext()->setContextProperty(QStringLiteral("uiResolution"), QVariantMap {
        { QStringLiteral("possible"), uiResolution.possible }, { QStringLiteral("anyOutput"), uiResolution.anyOutput },
        { QStringLiteral("mode"), uiResolution.mode }, { QStringLiteral("trial"), uiResolution.trial },
        { QStringLiteral("choices"), uiResolution.choices }, { QStringLiteral("stretch"), uiResolution.stretch },
        { QStringLiteral("driverPatched"), uiResolution.driverPatched } });
    engine.loadFromModule("NoNameOS", "Main");
    // Performance meter (developer only): logging with NONAMEOS_PERF_METER=1 or during the speed test
    if (const auto roots = engine.rootObjects(); !roots.isEmpty()) {
        PerfMeter::instance()->attach(qobject_cast<QQuickWindow *>(roots.first()), renderTest);
        if (qEnvironmentVariableIntValue("NONAMEOS_PERF_METER") == 1 || qEnvironmentVariableIntValue("NONAMEOS_PERF") == 1)
            PerfMeter::instance()->setLogging(true);
    }
#ifdef Q_OS_LINUX
    if (backend->onBox()) {
        installShotSignal(app, engine);
        installPerfSignal(app);
    }
#endif

    const int result = app.exec();
    backend->shutdown();
    qCInfo(lcApp) << "Exiting with code" << result;
    return result;
}
