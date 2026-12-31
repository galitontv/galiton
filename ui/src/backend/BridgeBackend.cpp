#include "backend/BridgeBackend.h"

#include "backend/AppIconImages.h"
#include "backend/StoreImages.h"
#include "backend/PiconImages.h"
#include "backend/StepAside.h"
#include "logging/Log.h"

#include <QDateTime>
#include <QGuiApplication>
#include <qpa/qplatformnativeinterface.h>
#include <QCoreApplication>
#include <QEventLoop>
#include <QPointer>
#include <QUrl>

#include <memory>

namespace {

// When this UI process started (program load), to tell an install made before it from one made by it
const qint64 kUiStarted = QDateTime::currentSecsSinceEpoch();
constexpr qint64 kEpgRetrySecs = 60;   // never ask the box for the same EPG more often
constexpr int kEpgCheckMs = 30000;
constexpr qint64 kSignalRetrySecs = 5;
constexpr int kMaxRefs = 200;          // the bridge answers at most this many channels per request
constexpr qint64 kUpcomingHours = 12;

QVariantMap emptyNowNext()
{
    return { { QStringLiteral("now"), QVariantMap() }, { QStringLiteral("next"), QVariantMap() } };
}

// Bridge event { begin, duration, title, short, extended } -> programme map
QVariantMap programme(const QVariant &value)
{
    const QVariantMap event = value.toMap();
    const qint64 start = event.value(QStringLiteral("begin")).toLongLong();
    if (start <= 0)
        return {};
    QString description = event.value(QStringLiteral("extended")).toString().trimmed();
    if (description.isEmpty())
        description = event.value(QStringLiteral("short")).toString().trimmed();
    return {
        { QStringLiteral("title"), event.value(QStringLiteral("title")).toString() },
        { QStringLiteral("start"), start },
        { QStringLiteral("end"), start + event.value(QStringLiteral("duration")).toLongLong() },
        { QStringLiteral("description"), description },
        { QStringLiteral("eit"), event.value(QStringLiteral("id")) },   // Enigma2's number of the programme, for a timer
    };
}

// A channel of the box's tuner: not a recording file, nor a stream (their references hold a path or a link)
bool isTunerChannel(const QString &ref)
{
    return ref.startsWith(QLatin1String("1:")) && !ref.contains(QLatin1Char('/'));
}

bool failed(const QVariantMap &reply)
{
    return reply.isEmpty() || reply.value(QStringLiteral("type")).toString() == QLatin1String("error");
}
}

BridgeBackend::BridgeBackend(const Config &config, QObject *parent)
    : Backend(parent)
    , m_config(config)
    , m_client(config.host, config.port, config.token, this)
{
    qCInfo(lcBackend) << (m_config.onBox ? "Bridge on this box:" : "Bridge on the box:") << m_config.host
                      << "port" << m_config.port << (m_config.token.isEmpty() ? "without a token" : "with a token");
    connect(&m_client, &BridgeClient::ready, this, [this](const QVariantMap &hello) {
        m_bridgeVersion = hello.value(QStringLiteral("version")).toString();
    });
    connect(&m_client, &BridgeClient::ready, this, &BridgeBackend::onReady);
    connect(&m_client, &BridgeClient::lost, this, &BridgeBackend::onLost);
    // Never connected (box off, wrong address, refused token): screens show "cannot reach the box"
    connect(&m_client, &BridgeClient::failed, this, [this] {
        if (m_unreachable)
            return;   // already said; the client keeps trying every few seconds
        qCWarning(lcBackend) << "Cannot reach the bridge at" << m_config.host << "- trying again";
        m_unreachable = true;
        emit connectedChanged();
    });
    connect(&m_client, &BridgeClient::event, this, [this](const QString &name, const QVariantMap &message) {
        // Software update progress and results (bridge updates.py)
        if (name == QLatin1String("softwareUpdate")) {
            m_softwareUpdate = message.value(QStringLiteral("update")).toMap();
            // The bridge cancelled the restart it had reserved (a recording started...)
            if (m_softwareUpdate.value(QStringLiteral("result")).toMap().contains(QStringLiteral("restartError")))
                m_updateRestartAsked = false;
            emit softwareUpdateChanged();
            return;
        }
        // Store progress and results (bridge store.py)
        if (name == QLatin1String("store")) {
            setStore(message.value(QStringLiteral("store")).toMap());
            return;
        }
        // User feeds in the Store: feeds, the job running and its result (bridge plugins.py)
        if (name == QLatin1String("plugins")) {
            m_pluginStore = message.value(QStringLiteral("plugins")).toMap();
            emit pluginStoreChanged();
            return;
        }
        // IPTV refresh progress and result (bridge iptv_api.py)
        if (name == QLatin1String("iptvRefresh")) {
            iptvRefreshEvent(message.value(QStringLiteral("refresh")).toMap());
            return;
        }
        // The box matched IPTV channels to Enigma2's guide again (after an EPG Import run)
        if (name == QLatin1String("iptvGuideChanged")) {
            iptvGuideChangedEvent();
            return;
        }
        // The IPTV stream ended by itself (the provider closed it); the box has closed it too
        if (name == QLatin1String("iptvEnded")) {
            iptvEndedEvent(message.value(QStringLiteral("account")).toInt(), message.value(QStringLiteral("key")).toString(),
                           message.value(QStringLiteral("why"), QStringLiteral("end")).toString());
            return;
        }
        // The IPTV channel playing is starting, reconnecting or really playing (bridge 0.67)
        if (name == QLatin1String("iptvPhase")) {
            iptvPhaseEvent(message.value(QStringLiteral("account")).toInt(), message.value(QStringLiteral("key")).toString(),
                           message.value(QStringLiteral("phase")).toString());
            return;
        }
        // The box started at a safe 1080p (screen without a list of modes): show the offer
        // avChanged: a picture try ran out by itself and the box went back (bridge 0.29.0)
        if (name == QLatin1String("avSafeStart") || name == QLatin1String("avChanged")) {
            loadAv();
            return;
        }
        // The channel changed, whoever changed it (us, the remote, a timer)
        if (name == QLatin1String("serviceChanged")) {
            // A new service has new audio tracks and subtitles: ask again when needed.
            m_tracks.clear();
            emit tracksChanged();
            loadCurrent();
        }
        // SECURITY-RELEVANT (human review with bridge handover.py "outside"): an Enigma2 screen opened
        // without us (OpenWebif's web remote, a phone app, a web message, a timer question; bridge 0.38.0).
        // Our UI steps aside as after its own handover and comes back on handoverEnded. While we are asking
        // for a screen ourselves the answer decides: refused means the outside screen was there first.
        else if (name == QLatin1String("handoverStarted")) {
            if (message.value(QStringLiteral("screen")).toString() == QLatin1String("outside") && m_handover.isEmpty()) {
                if (m_handoverAsked)
                    m_outsideWaiting = true;
                else
                    enterOutsideHandover();
            }
        }
        // Enigma2's screen was closed (Exit): our UI comes back
        else if (name == QLatin1String("handoverEnded")) {
            m_rescueWait.stop();
            m_outsideWaiting = false;
            setHandover(QString());
            // The rescue could not close every screen (bridge 0.33.0): the UI offers to restart Enigma2
            if (message.value(QStringLiteral("stuck")).toBool())
                emit handoverStuck();
        }
        // Standby started or ended, whoever did it (us, a sleep timer, the end of a recording)
        else if (name == QLatin1String("standbyStarted") || name == QLatin1String("standbyEnded"))
            setStandbyState(name == QLatin1String("standbyStarted"));
        // Sleep timer set, changed or ended (bridge 0.31.0), and its one-minute warning
        else if (name == QLatin1String("sleepTimer") || name == QLatin1String("sleepTimerSoon")) {
            m_sleepTimer = message.value(QStringLiteral("sleepTimer")).toMap();
            emit sleepTimerChanged();
            if (name == QLatin1String("sleepTimerSoon"))
                emit sleepTimerSoon();
        }
        // The channel chosen last does not come: why, or {} when it does (tuners.py)
        else if (name == QLatin1String("tuneProblem"))
            setTuneProblem(message.value(QStringLiteral("problem")).toMap());
        // A timer started, ended or was changed, whoever did it: read the list again
        else if (name == QLatin1String("timersChanged"))
            loadTimers();
        // A step of a network change, the connection check or the Wi-Fi search (network.py)
        else if (name == QLatin1String("networkChanged"))
            loadNetwork();
        // A step of the dish test, the signal finder or the scan (dish.py): the whole state is in it
        else if (name == QLatin1String("dish")) {
            const bool scanned = m_dishState.value(QStringLiteral("job")).toString() == QLatin1String("scan");
            m_dishState = message.value(QStringLiteral("state")).toMap();
            emit dishStateChanged();
            if (scanned && m_dishState.value(QStringLiteral("job")).toString() != QLatin1String("scan"))
                reloadChannelData();   // new channels show at once
        }
        // A recording is about to change the channel or to close the IPTV stream, or has done it (takeover.py)
        else if (name == QLatin1String("recordingSoon"))
            emit recordingSoon(message);
        else if (name == QLatin1String("tvSwitched"))
            emit tvSwitched(message.value(QStringLiteral("name")).toString(), message.value(QStringLiteral("channel")).toString());
        // IPTV recordings (iptv_record.py): one gets no data; Enigma2 wanted to open a stream they leave no room for
        else if (name == QLatin1String("recordingProblem"))
            emit recordingProblem(message.value(QStringLiteral("why")).toString(), message.value(QStringLiteral("name")).toString(),
                                  message.value(QStringLiteral("channel")).toString());
        else if (name == QLatin1String("iptvRefused"))
            emit iptvRefused(message, {});
        else if (name == QLatin1String("recordingDone"))
            emit recordingDone(message.value(QStringLiteral("what")).toString(), message.value(QStringLiteral("recording")).toString(),
                               message.value(QStringLiteral("error")).toString());
        else if (name == QLatin1String("timerStarted")) {
            // A reminder has switched. Without a signal no "serviceChanged" follows and the box names no channel
            const QString ref = message.value(QStringLiteral("ref")).toString();
            if (message.value(QStringLiteral("kind")).toString() == QLatin1String("remind") && !ref.isEmpty() && !m_standby) {
                iptvPlayingFromBox({}, isTunerChannel(ref));
                playsNow(ref, message.value(QStringLiteral("channel")).toString());
            }
            loadCurrent();
            emit timerStarted(message.value(QStringLiteral("kind")).toString(), message.value(QStringLiteral("name")).toString(),
                              message.value(QStringLiteral("channel")).toString());
        }
    });
    m_rescueWait.setSingleShot(true);
    m_rescueWait.setInterval(6000);   // the bridge tries for about 3 s
    connect(&m_rescueWait, &QTimer::timeout, this, [this] {
        if (m_handover.isEmpty())
            return;
        qCWarning(lcBackend) << "Rescue: no answer from the box, taking the screen back";
        setHandover(QString());
        emit handoverStuck();
    });
    // When a programme ends, screens read again and the next one is fetched.
    m_epgTimer.setInterval(kEpgCheckMs);
    connect(&m_epgTimer, &QTimer::timeout, this, &BridgeBackend::checkEpgEnded);
    m_epgTimer.start();
    if (m_config.onBox) {
        m_uiStartup.setSingleShot(true);
        connect(&m_uiStartup, &QTimer::timeout, this, [this] {
            failUi(QStringLiteral("Remote ownership startup timed out"));
        });
        connect(&m_remote, &BoxRemote::failed, this, [this] {
            failUi(QStringLiteral("Remote input failed"));
        }, Qt::QueuedConnection);
        m_uiStartup.start(10000);
    }
    m_client.open();
}

void BridgeBackend::onReady()
{
    if (m_config.onBox)
        acquireUi();
    m_unreachable = false;
    emit connectedChanged();
    iptvReset();   // the box may have changed while we were away
    reloadChannelData();
    loadCurrent();
    // The picture settings: asked for before the sign-in (PictureSafety at start) is skipped, and the
    // bridge's safe start (1080p at power-on) may be announced before it, so ask once connected
    loadAv();
    m_client.request(QStringLiteral("power"), {}, [this](const QVariantMap &reply) {
        if (!failed(reply))
            setStandbyState(reply.value(QStringLiteral("standby")).toBool());
    });
    loadSleepTimer();
    loadTimers();   // the marks in the Guide
    // What the last update check found (also the bridge's nightly one, made while we were not
    // connected): the bell turns a found update into a message (Notifications.qml)
    loadSoftwareUpdate();
}

void BridgeBackend::onLost()
{
    if (m_config.onBox && !m_uiStopping && m_updateRestartAsked) {
        // We asked the bridge to restart Enigma2 for an update: losing it is expected. Exit 44 =
        // "restart for an update" for the box's start script: wait for the bridge, start again, and
        // do not count it as a failure (its guard gives up after 3 failures in 10 minutes).
        m_uiStopping = true;
        m_uiStartup.stop();
        m_remote.close();
        qCInfo(lcBackend) << "Software update: Enigma2 restarts, interface comes back after it";
        QCoreApplication::exit(44);
    } else if (m_config.onBox && !m_uiStopping) {
        failUi(QStringLiteral("Bridge connection lost"));
    }
    qCInfo(lcBackend) << "Lost the connection to the bridge";
    m_unreachable = true;
    setTuneProblem({});
    // Requests that were on their way are gone: ask again after reconnecting.
    m_loading.clear();
    m_piconQueue.clear();
    m_piconBusy = false;
    m_epgLoading.clear();
    m_guideLoading.clear();
    // Without the bridge we would never hear that Enigma2's screen closed: take the screen back
    m_handoverAsked = false;
    m_outsideWaiting = false;
    setHandover(QString());
    if (m_stepAside)
        updateStepAside();   // also when the handover was only asked for
    emit connectedChanged();
}

void BridgeBackend::loadBouquets()
{
    m_client.request(QStringLiteral("bouquets"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;
        m_bouquets.clear();
        QSet<QString> ids;
        for (const QVariant &entry : reply.value(QStringLiteral("bouquets")).toList()) {
            const QVariantMap bouquet = entry.toMap();
            const QString id = bouquet.value(QStringLiteral("ref")).toString();
            ids.insert(id);
            m_bouquets << QVariantMap{
                { QStringLiteral("id"), id },
                { QStringLiteral("name"), bouquet.value(QStringLiteral("name")).toString() },
                { QStringLiteral("type"), QStringLiteral("tv") },
                // unknown until its channels load
                { QStringLiteral("count"), m_bouquetChannels.contains(id) ? int(m_bouquetChannels.value(id).size()) : -1 },
            };
        }
        // Lists removed on the box are forgotten, with their channels
        const QStringList known = m_bouquetChannels.keys();
        for (const QString &id : known) {
            if (ids.contains(id))
                continue;
            m_bouquetChannels.remove(id);
            m_staleBouquets.remove(id);
            m_refBouquet.removeIf([&id](const auto &it) { return it.value() == id; });
        }
        qCInfo(lcBackend) << "Loaded" << m_bouquets.size() << "bouquets";
        // Home's shelf shows the first bouquet (Favourites) at once: load it now. Asked only from
        // Home's bindings at start, it never arrived until Home was opened a second time.
        if (!m_bouquets.isEmpty()) {
            const QString first = m_bouquets.first().toMap().value(QStringLiteral("id")).toString();
            if (bouquetNeeded(first))
                loadChannels(first);
        }
        notifyDataChanged();
    });
}

// Channels may have been added, renamed, moved or removed: every list read so far is asked for again
// when a screen shows it, and so is the satellite guide (channel details and picons are kept). The
// old rows stay until the answer arrives.
void BridgeBackend::reloadChannelData()
{
    if (!m_client.isReady())
        return;
    if (!m_bouquets.isEmpty())
        qCInfo(lcBackend) << "Reading the channel lists again";
    const QStringList known = m_bouquetChannels.keys();
    m_staleBouquets = QSet<QString>(known.cbegin(), known.cend());
    m_loading.clear();   // an answer on its way may be from before the change
    m_epgFetchedAt.clear();
    m_upcomingFetchedAt.clear();
    m_guide.clear();
    m_guideLoading.clear();
    loadBouquets();
}

// Only lists the box still has are asked for (a screen may hold the id of a removed one for a moment).
bool BridgeBackend::bouquetNeeded(const QString &id) const
{
    if (id.isEmpty() || m_loading.contains(id) || (m_bouquetChannels.contains(id) && !m_staleBouquets.contains(id)))
        return false;
    for (const QVariant &bouquet : m_bouquets) {
        if (bouquet.toMap().value(QStringLiteral("id")).toString() == id)
            return true;
    }
    return m_bouquets.isEmpty();
}

void BridgeBackend::loadCurrent()
{
    m_client.request(QStringLiteral("current"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;
        const QString ref = reply.value(QStringLiteral("ref")).toString();
        if (!m_tuneProblem.value(QStringLiteral("kept")).toBool())
            setTuneProblem(reply.value(QStringLiteral("tuneProblem")).toMap());
        // The box says which IPTV channel plays (bridge 0.24.0+), so the infobar is right after a UI restart
        if (!ref.isEmpty())
            iptvPlayingFromBox(reply.value(QStringLiteral("iptv")).toMap(), isTunerChannel(ref));
        playsNow(ref, reply.value(QStringLiteral("name")).toString());
    });
}

// Another channel plays on the box, chosen by something else than our zap
void BridgeBackend::playsNow(const QString &ref, const QString &name)
{
    if (ref.isEmpty() || ref == m_current)
        return;
    // Its bouquet may not be loaded yet: keep the name so Home can show it.
    if (!m_channels.contains(ref)) {
        m_channels.insert(ref, {
            { QStringLiteral("ref"), ref },
            { QStringLiteral("name"), displayName(name) },
            { QStringLiteral("number"), 0 },
            { QStringLiteral("picon"), QString() },
            { QStringLiteral("hd"), false },
            { QStringLiteral("encrypted"), false },
        });
        if (!m_picons.contains(ref))
            loadPicons({ ref });
    }
    m_current = ref;
    m_signal.clear();
    m_signalFetchedAt = -1;
    // Never log the reference: IPTV ones can hold logins.
    qCInfo(lcBackend) << "Playing now:" << m_channels.value(ref).value(QStringLiteral("name")).toString();
    emit currentChanged();
}

void BridgeBackend::loadChannels(const QString &bouquetId)
{
    m_loading.insert(bouquetId);
    m_client.request(QStringLiteral("channels"), { { QStringLiteral("bouquet"), bouquetId } },
                     [this, bouquetId](const QVariantMap &reply) {
        // On failure the bouquet stays unloaded, so the next visit tries again.
        m_loading.remove(bouquetId);
        if (failed(reply))
            return;
        m_staleBouquets.remove(bouquetId);
        m_refBouquet.removeIf([&bouquetId](const auto &it) { return it.value() == bouquetId; });
        QVariantList list;
        int position = 0;
        for (const QVariant &entry : reply.value(QStringLiteral("channels")).toList()) {
            const QVariantMap service = entry.toMap();
            const QString ref = service.value(QStringLiteral("ref")).toString();
            ++position;
            if (ref.isEmpty())
                continue;
            const QString name = displayName(service.value(QStringLiteral("name")).toString());
            const int number = service.value(QStringLiteral("number")).toInt();
            const QVariantMap channel{
                { QStringLiteral("ref"), ref },
                { QStringLiteral("name"), name },
                { QStringLiteral("number"), number > 0 ? number : position },
                { QStringLiteral("picon"), m_picons.value(ref) },
                { QStringLiteral("hd"), name.contains(QLatin1String("HD")) },
                { QStringLiteral("encrypted"), false },   // known only for the channel playing (signal)
            };
            m_channels.insert(ref, channel);
            m_refBouquet.insert(ref, bouquetId);
            list << channel;
        }
        m_bouquetChannels.insert(bouquetId, list);
        QStringList refs;
        for (const QVariant &channel : std::as_const(list)) {
            const QString ref = channel.toMap().value(QStringLiteral("ref")).toString();
            if (!m_picons.contains(ref))
                refs << ref;
        }
        loadPicons(refs);
        for (QVariant &bouquet : m_bouquets) {
            QVariantMap map = bouquet.toMap();
            if (map.value(QStringLiteral("id")).toString() != bouquetId)
                continue;
            map[QStringLiteral("count")] = list.size();
            bouquet = map;
            qCInfo(lcBackend) << "Loaded" << list.size() << "channels in" << map.value(QStringLiteral("name")).toString();
        }
        notifyDataChanged();
    });
}

// The user's own picons, found by the bridge the way Enigma2 finds them. On the box the UI
// reads the file; on the PC the bridge sends the picture itself (smaller batches).
void BridgeBackend::loadPicons(const QStringList &refs)
{
    m_piconQueue = refs + m_piconQueue;
    if (!m_piconBusy)
        nextPicons();
}

void BridgeBackend::nextPicons()
{
    const int batch = m_config.onBox ? 200 : 50;
    m_piconBusy = !m_piconQueue.isEmpty();
    if (!m_piconBusy)
        return;
    QVariantMap params{ { QStringLiteral("refs"), QVariant(m_piconQueue.mid(0, batch)) } };
    m_piconQueue = m_piconQueue.mid(batch);
    if (!m_config.onBox)
        params.insert(QStringLiteral("data"), true);
    m_client.request(QStringLiteral("picons"), params, [this](const QVariantMap &reply) {
        // The next batch goes out first, so a failed one does not stop the rest
        nextPicons();
        if (failed(reply))
            return;
        const QVariantMap found = reply.value(QStringLiteral("picons")).toMap();
        if (found.isEmpty())
            return;
        for (auto it = found.cbegin(); it != found.cend(); ++it) {
            const QString value = it.value().toString();
            if (m_config.onBox) {
                m_picons.insert(it.key(), QUrl::fromLocalFile(value).toString());
                continue;
            }
            const QString png = value.section(QLatin1Char(','), 1);
            const QString url = PiconImages::instance()->add(it.key(), QByteArray::fromBase64(png.toLatin1()));
            if (!url.isEmpty())
                m_picons.insert(it.key(), url);
        }
        // Fill the cached lists so screens get the logo on their next read
        for (QVariantList &list : m_bouquetChannels) {
            for (QVariant &entry : list) {
                QVariantMap channel = entry.toMap();
                const QString ref = channel.value(QStringLiteral("ref")).toString();
                if (found.contains(ref) && m_picons.contains(ref)) {
                    channel[QStringLiteral("picon")] = m_picons.value(ref);
                    entry = channel;
                    m_channels.insert(ref, channel);
                }
            }
        }
        qCInfo(lcBackend) << "Picons found:" << found.size();
        notifyDataChanged();
    });
}

QVariantMap BridgeBackend::channel(const QString &ref) const
{
    QVariantMap map = m_channels.value(ref);
    if (!map.isEmpty() && map.value(QStringLiteral("picon")).toString().isEmpty() && m_picons.contains(ref))
        map[QStringLiteral("picon")] = m_picons.value(ref);
    return map;
}

QVariantList BridgeBackend::channels(const QString &bouquetId) const
{
    if (m_client.isReady() && bouquetNeeded(bouquetId)) {
        // Screens read through const calls; fetching only fills our cache.
        const_cast<BridgeBackend *>(this)->loadChannels(bouquetId);
    }
    return m_bouquetChannels.value(bouquetId);
}

QVariantMap BridgeBackend::nowNext(const QString &ref) const
{
    if (ref.isEmpty())
        return emptyNowNext();
    const bool inBouquet = m_refBouquet.contains(ref);
    const QString key = inBouquet ? m_refBouquet.value(ref) : ref;
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    const qint64 nowEnds = m_epg.value(ref).value(QStringLiteral("now")).toMap()
                               .value(QStringLiteral("end")).toLongLong();
    const bool neverFetched = !m_epgFetchedAt.contains(key);
    const bool ended = nowEnds > 0 && nowEnds <= now && m_epgFetchedAt.value(key) + kEpgRetrySecs <= now;
    if ((neverFetched || ended) && !m_epgLoading.contains(key) && m_client.isReady()) {
        QStringList refs;
        if (inBouquet) {
            for (const QVariant &channel : m_bouquetChannels.value(key))
                refs << channel.toMap().value(QStringLiteral("ref")).toString();
        } else {
            refs << ref;
        }
        // Screens read through const calls; fetching only fills our cache.
        const_cast<BridgeBackend *>(this)->loadEpg(key, refs);
    }
    return m_epg.value(ref, emptyNowNext());
}

// One request per 200 channels; a big bouquet takes a few.
void BridgeBackend::loadEpg(const QString &key, const QStringList &refs)
{
    m_epgLoading.insert(key);
    m_epgFetchedAt.insert(key, QDateTime::currentSecsSinceEpoch());
    auto remaining = std::make_shared<int>(0);
    for (qsizetype i = 0; i < refs.size(); i += kMaxRefs) {
        ++*remaining;
        m_client.request(QStringLiteral("epgNow"), { { QStringLiteral("refs"), QVariant(refs.mid(i, kMaxRefs)) } },
                         [this, key, remaining](const QVariantMap &reply) {
            if (--*remaining == 0)
                m_epgLoading.remove(key);
            if (failed(reply))
                return;
            const QVariantMap epg = reply.value(QStringLiteral("epg")).toMap();
            for (auto it = epg.cbegin(); it != epg.cend(); ++it) {
                const QVariantMap item = it.value().toMap();
                m_epg.insert(it.key(), { { QStringLiteral("now"), programme(item.value(QStringLiteral("now"))) },
                                         { QStringLiteral("next"), programme(item.value(QStringLiteral("next"))) } });
            }
            qCInfo(lcBackend) << "Loaded EPG for" << epg.size() << "channels";
            notifyEpgChanged();
        });
    }
    if (*remaining == 0)
        m_epgLoading.remove(key);
}

QVariantList BridgeBackend::upcoming(const QString &ref) const
{
    if (ref.isEmpty())
        return {};
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    QVariantList list;
    for (const QVariant &item : m_upcoming.value(ref)) {
        if (item.toMap().value(QStringLiteral("start")).toLongLong() > now)
            list << item;
    }
    // Fetch once, then again when a listed programme has started (at most once a minute).
    const bool stale = list.size() < m_upcoming.value(ref).size() - 1;
    const qint64 fetchedAt = m_upcomingFetchedAt.value(ref, -1);
    if (m_client.isReady() && (fetchedAt < 0 || (stale && fetchedAt + kEpgRetrySecs <= now)))
        const_cast<BridgeBackend *>(this)->loadUpcoming(ref);
    return list.mid(0, 2);
}

void BridgeBackend::loadUpcoming(const QString &ref)
{
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    m_upcomingFetchedAt.insert(ref, now);
    m_client.request(QStringLiteral("epgRange"),
                     { { QStringLiteral("refs"), QVariant(QStringList{ ref }) },
                       { QStringLiteral("from"), now }, { QStringLiteral("to"), now + kUpcomingHours * 3600 } },
                     [this, ref](const QVariantMap &reply) {
        if (failed(reply))
            return;
        QVariantList list;
        for (const QVariant &event : reply.value(QStringLiteral("epg")).toMap().value(ref).toList()) {
            const QVariantMap item = programme(event);
            if (!item.isEmpty())
                list << item;
            if (list.size() >= 6)   // plenty for the infobar
                break;
        }
        m_upcoming.insert(ref, list);
        notifyEpgChanged();
    });
}

QVariantMap BridgeBackend::guide(const QString &bouquetId, qint64 from, qint64 to, int page) const
{
    if (bouquetId.isEmpty() || to <= from || page < 0)
        return {};
    const QString key = bouquetId + QLatin1Char('|') + QString::number(page) + QLatin1Char('|')
                        + QString::number(from) + QLatin1Char('|') + QString::number(to);
    // The guide needs the bouquet's channels first; their arrival makes the screen ask again.
    const QVariantList list = channels(bouquetId).mid(page * kGuidePage, kGuidePage);
    if (!m_guide.contains(key) && !m_guideLoading.contains(key) && !list.isEmpty() && m_client.isReady()) {
        QStringList refs;
        for (const QVariant &channel : list)
            refs << channel.toMap().value(QStringLiteral("ref")).toString();
        const_cast<BridgeBackend *>(this)->loadGuide(key, refs, from, to);
    }
    return m_guide.value(key);
}

void BridgeBackend::loadGuide(const QString &key, const QStringList &refs, qint64 from, qint64 to)
{
    m_guideLoading.insert(key);
    // Keep the cache small: only a few windows per bouquet are ever looked at.
    if (m_guide.size() > 40)
        m_guide.clear();
    m_guide.insert(key, {});
    auto remaining = std::make_shared<int>(0);
    for (qsizetype i = 0; i < refs.size(); i += kMaxRefs) {
        ++*remaining;
        m_client.request(QStringLiteral("epgRange"),
                         { { QStringLiteral("refs"), QVariant(refs.mid(i, kMaxRefs)) },
                           { QStringLiteral("from"), from }, { QStringLiteral("to"), to } },
                         [this, key, remaining](const QVariantMap &reply) {
            const bool last = --*remaining == 0;
            if (last)
                m_guideLoading.remove(key);
            if (failed(reply)) {
                if (last && m_guide.value(key).isEmpty())
                    m_guide.remove(key);   // not stored, so the next look tries again
                return;
            }
            QVariantMap result = m_guide.value(key);
            int count = 0;
            const QVariantMap epg = reply.value(QStringLiteral("epg")).toMap();
            for (auto it = epg.cbegin(); it != epg.cend(); ++it) {
                QVariantList list;
                for (const QVariant &event : it.value().toList()) {
                    const QVariantMap item = programme(event);
                    if (!item.isEmpty())
                        list << item;
                }
                count += list.size();
                if (!list.isEmpty())
                    result.insert(it.key(), list);
            }
            m_guide.insert(key, result);
            qCInfo(lcBackend) << "Loaded guide:" << count << "programmes for" << epg.size() << "channels";
            notifyEpgChanged();
        });
    }
    if (*remaining == 0)
        m_guideLoading.remove(key);
}

QVariantMap BridgeBackend::serviceInfo(const QString &ref) const
{
    QString snr, ecm;
    if (!ref.isEmpty() && ref == m_current) {
        const qint64 now = QDateTime::currentSecsSinceEpoch();
        if (m_client.isReady() && (m_signalFetchedAt < 0 || m_signalFetchedAt + kSignalRetrySecs <= now))
            const_cast<BridgeBackend *>(this)->loadSignal();
        const QVariant db = m_signal.value(QStringLiteral("snrDb"));
        const QVariant percent = m_signal.value(QStringLiteral("snr"));
        if (!db.isNull() && db.isValid())
            snr = QStringLiteral("%1 dB").arg(db.toDouble(), 0, 'f', 1);
        else if (!percent.isNull() && percent.isValid())
            snr = QStringLiteral("%1%").arg(percent.toInt());
        const QVariantMap info = m_signal.value(QStringLiteral("ecm")).toMap();
        ecm = info.value(QStringLiteral("time")).toString();
        if (!ecm.isEmpty() && !ecm.contains(QLatin1String("ms")))
            ecm += QStringLiteral(" ms");
    }
    return { { QStringLiteral("source"), sourceText(ref) }, { QStringLiteral("snr"), snr },
             { QStringLiteral("ecm"), ecm }, { QStringLiteral("snrPercent"), m_signal.value(QStringLiteral("snr")) },
             { QStringLiteral("snrDb"), m_signal.value(QStringLiteral("snrDb")) },
             { QStringLiteral("strength"), m_signal.value(QStringLiteral("agc")) },
             { QStringLiteral("ber"), m_signal.value(QStringLiteral("ber")) },
             { QStringLiteral("video"), m_signal.value(QStringLiteral("video")) },
             { QStringLiteral("txt"), m_signal.value(QStringLiteral("txt")) },        // bridge does not send these yet:
             { QStringLiteral("hbbtv"), m_signal.value(QStringLiteral("hbbtv")) } };  // undefined = badge dimmed
}

void BridgeBackend::loadSignal()
{
    m_signalFetchedAt = QDateTime::currentSecsSinceEpoch();
    m_client.request(QStringLiteral("signal"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;
        if (reply == m_signal)
            return;
        m_signal = reply;
        notifyEpgChanged();
    });
}

void BridgeBackend::loadInfobarSignal()
{
    loadSignal();
    loadTunerSignal();
}

void BridgeBackend::checkEpgEnded()
{
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    for (auto it = m_epg.cbegin(); it != m_epg.cend(); ++it) {
        const qint64 end = it.value().value(QStringLiteral("now")).toMap().value(QStringLiteral("end")).toLongLong();
        if (end > 0 && end <= now) {
            notifyEpgChanged();
            return;
        }
    }
}

bool BridgeBackend::zap(const QString &ref)
{
    if (ref.isEmpty()) {
        qCWarning(lcBackend) << "Zap refused, no channel given";
        return false;
    }
    if (!m_client.isReady()) {
        qCWarning(lcBackend) << "Zap not possible: not connected to the bridge";
        return false;
    }
    const QString name = m_channels.value(ref).value(QStringLiteral("name")).toString();
    iptvSatelliteZap();   // the box closes the IPTV stream when another channel plays
    // The box plays it already; on the PC, OK on it starts the video here.
    if (ref == m_current) {
        playOnPc(ref);
        return true;
    }
    setTuneProblem({});
    // The bridge only zaps to channels in the box's bouquets, and stops the old one first.
    m_client.request(QStringLiteral("zap"), { { QStringLiteral("ref"), ref } }, [this, ref, name](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Box refused zap to" << name << reply.value(QStringLiteral("error")).toString();
            // No free tuner: nothing was closed, the old picture goes on (an IPTV one too)
            if (reply.contains(QStringLiteral("why")))
                setTuneProblem({ { QStringLiteral("why"), reply.value(QStringLiteral("why")) },
                                 { QStringLiteral("channel"), reply.value(QStringLiteral("channel")) },
                                 { QStringLiteral("recordings"), reply.value(QStringLiteral("recordings")) },
                                 { QStringLiteral("kept"), true } });
            loadCurrent();
            return;
        }
        qCInfo(lcBackend) << "Zapped to" << name;
        m_current = ref;
        m_signal.clear();
        m_signalFetchedAt = -1;
        playOnPc(ref);
        emit currentChanged();
    });
    return true;
}

// PC only: watch the box's tuner through its stream port (Enigma2 tunes, one stream).
// Internet channels are left to the box: the PC opening them too would be a second
// connection, allowed only with the developer switch for testing.
void BridgeBackend::playOnPc(const QString &ref)
{
    if (m_config.onBox)
        return;
    QString url;
    if (!isInternetRef(ref)) {
        url = QStringLiteral("http://%1:%2/%3").arg(m_config.host).arg(m_config.streamPort)
                  .arg(QString::fromLatin1(QUrl::toPercentEncoding(ref, ":")));
    } else if (m_config.allowSecondStream) {
        // Bridge 0.22+ hides stream links (they hold logins): then there is nothing to play here
        url = internetStreamUrl(ref);
        qCInfo(lcBackend) << (url.isEmpty() ? "Internet channel: the box hides its link, plays on the box only"
                                            : "Internet channel on the PC too (developer switch: second connection)");
    } else {
        qCInfo(lcBackend) << "Internet channel: plays on the box only";
    }
    if (url == m_liveUrl)
        return;
    m_liveUrl = url;
    emit currentChanged();
}

void BridgeBackend::setHandover(const QString &screen)
{
    if (screen == m_handover)
        return;
    if (screen.isEmpty())
        qCInfo(lcBackend) << "Handover ended, back from" << m_handover;
    const bool ended = screen.isEmpty();
    m_handover = screen;
    emit handoverChanged();
    updateLayer();
    if (ended)
        reloadChannelData();   // a scan or an edit there shows at once (nothing without a connection)
}

// HUMAN REVIEW (graphics): our see-through layer covered Enigma2's menus on the Zero 4K (connector
// 0.1.3+), so during a handover the whole layer is hidden through connector 0.1.5. Older connectors
// do not offer the function: then nothing changes.
void BridgeBackend::updateLayer()
{
    using SetLayerVisible = void (*)(bool);
    QPlatformNativeInterface *native = QGuiApplication::platformNativeInterface();
    const auto setVisible = native ? reinterpret_cast<SetLayerVisible>(
                                         native->nativeResourceForIntegration("nonameos_setlayervisible"))
                                   : nullptr;
    if (setVisible)
        setVisible(m_handover.isEmpty() || m_standby);
    else
        updateStepAside();
}

// HUMAN REVIEW (graphics): a box without the layer switch (Trio 4K, eglfs_mali). Our window is hidden
// and the picture memory cleared from the moment a handover is asked for until it ends or fails (not
// in standby, like the layer above). The Zero 4K never gets here: its connector has the layer switch.
bool BridgeBackend::needsStepAside() const
{
    if (!m_config.onBox)
        return false;
    QPlatformNativeInterface *native = QGuiApplication::platformNativeInterface();
    return !(native && native->nativeResourceForIntegration("nonameos_setlayervisible"));
}

void BridgeBackend::updateStepAside()
{
    if (!m_stepAside) {
        if (!needsStepAside())
            return;
        m_stepAside = std::make_unique<StepAside>(StepAside::boxActions());
    }
    m_stepAside->setWanted((m_handoverAsked || !m_handover.isEmpty()) && !m_standby);
}

bool BridgeBackend::handover(const QString &screen)
{
    return askForScreen(QStringLiteral("handover"), { { QStringLiteral("screen"), screen } }, screen);
}

// The bridge opens the screen (or a plugin, or the player); our UI steps aside once it says ok.
bool BridgeBackend::askForScreen(const QString &request, const QVariantMap &params, const QString &screen)
{
    if (!m_client.isReady() || !m_handover.isEmpty()) {
        qCWarning(lcBackend) << "Handover to" << screen << "refused:"
                             << (m_handover.isEmpty() ? "no bridge connection" : "a screen is already open");
        return false;
    }
    // A box without the layer switch: our UI steps aside BEFORE Enigma2 draws its screen
    m_handoverAsked = true;
    if (needsStepAside())
        updateStepAside();
    m_client.request(request, params, [this, screen](const QVariantMap &reply) {
        m_handoverAsked = false;
        if (failed(reply)) {
            const QString error = reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString();
            qCWarning(lcBackend) << "Handover to" << screen << "failed:" << error;
            handoverRefused(screen, error);
            return;
        }
        qCInfo(lcBackend) << "Handover to Enigma2 screen" << screen;
        m_outsideWaiting = false;
        setHandover(screen);
    });
    return true;
}

// Our request for a screen was refused. If a screen opened from outside beat it (and is still there),
// our UI steps aside for that one; otherwise it comes back and the screen that asked is told.
void BridgeBackend::handoverRefused(const QString &name, const QString &error)
{
    if (m_outsideWaiting) {
        m_outsideWaiting = false;
        enterOutsideHandover();
        return;
    }
    if (m_stepAside)
        updateStepAside();   // back on the screen
    emit handoverFailed(name, error);
}

void BridgeBackend::enterOutsideHandover()
{
    qCInfo(lcBackend) << "An Enigma2 screen was opened from outside our UI: stepping aside";
    setHandover(QStringLiteral("outside"));
    // Trio 4K: stepping aside cleared the picture memory we share with Enigma2, which wiped the screen it
    // had already drawn (box test 29 Nov). Shortly after (a last frame of ours may still be shown), the
    // bridge draws that screen again.
    if (!needsStepAside())
        return;
    QTimer::singleShot(300, this, [this] {
        if (m_handover == QLatin1String("outside") && m_client.isReady())
            m_client.request(QStringLiteral("handoverRedraw"), {}, [](const QVariantMap &reply) {
                if (failed(reply))
                    qCWarning(lcBackend) << "Enigma2 screen not drawn again:"
                                         << reply.value(QStringLiteral("error")).toString();
            });
    });
}

void BridgeBackend::setStandbyState(bool standby)
{
    if (standby == m_standby)
        return;
    qCInfo(lcBackend) << (standby ? "Box in standby" : "Box awake");
    m_standby = standby;
    emit standbyChanged();
    updateLayer();
}

// The Standby screen is Enigma2's; the bridge's notice then confirms it.
bool BridgeBackend::setStandby(bool standby)
{
    if (!m_client.isReady()) {
        qCWarning(lcBackend) << (standby ? "Standby" : "Wake up") << "refused: no bridge connection";
        return false;
    }
    m_client.request(QStringLiteral("power"), { { QStringLiteral("standby"), standby } },
                     [this, standby](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << (standby ? "Standby" : "Wake up") << "failed:" << reply.value(QStringLiteral("error")).toString();
            return;
        }
        setStandbyState(standby);
    });
    return true;
}

// Sleep timer (bridge power.py): an older bridge answers "unknown type" and the row stays "Off".
void BridgeBackend::loadSleepTimer()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("sleepTimer"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;
        m_sleepTimer = reply.value(QStringLiteral("sleepTimer")).toMap();
        emit sleepTimerChanged();
    });
}

bool BridgeBackend::setSleepTimer(int minutes)
{
    if (!m_client.isReady()) {
        qCWarning(lcBackend) << "Sleep timer refused: no bridge connection";
        return false;
    }
    qCInfo(lcBackend) << "Sleep timer:" << minutes << "min";
    m_client.request(QStringLiteral("sleepTimer"), { { QStringLiteral("minutes"), minutes } },
                     [this](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Sleep timer failed:" << reply.value(QStringLiteral("error")).toString();
            return;
        }
        m_sleepTimer = reply.value(QStringLiteral("sleepTimer")).toMap();
        emit sleepTimerChanged();
    });
    return true;
}

// SECURITY-CRITICAL (human review): asks the box to restart Enigma2 ("enigma2") or reboot ("box").
// Losing the bridge afterwards is expected: exit 44, like a restart for an update, so the box's start
// script waits for the bridge and starts the UI again without counting it as a failure.
bool BridgeBackend::restartBox(const QString &what)
{
    if (!m_client.isReady() || m_uiStopping) {
        qCWarning(lcBackend) << "Restart refused: no bridge connection";
        return false;
    }
    qCInfo(lcBackend) << "Asking the box to restart:" << what;
    m_client.request(QStringLiteral("powerRestart"), { { QStringLiteral("restart"), what } },
                     [this, what](const QVariantMap &reply) {
        // "restarting": one is already on its way (a second press), so nothing failed
        if (failed(reply) && reply.value(QStringLiteral("error")).toString() != QLatin1String("restarting")) {
            const QString error = reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString();
            qCWarning(lcBackend) << "Restart of" << what << "refused:" << error;
            emit restartFailed(error);
            return;
        }
        m_updateRestartAsked = true;   // the same expected loss of the bridge as after an update
    });
    return true;
}

// Enigma2's audio/subtitle language and time zone (bridge 0.32.0; an older bridge: the rows stay hidden)
void BridgeBackend::loadBoxSettings()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("boxSettings"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;
        m_boxSettings = reply.value(QStringLiteral("settings")).toMap();
        emit boxSettingsChanged();
    });
}

// SECURITY-CRITICAL (human review): writes one of four Enigma2 settings; the bridge accepts only
// values from Enigma2's own list.
bool BridgeBackend::setBoxSetting(const QString &key, const QString &value)
{
    if (!m_client.isReady())
        return false;
    qCInfo(lcBackend) << "Box setting" << key << "->" << value;
    m_client.request(QStringLiteral("boxSettingSet"), { { QStringLiteral("key"), key }, { QStringLiteral("value"), value } },
                     [this, key](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Box setting" << key << "refused:" << reply.value(QStringLiteral("error")).toString();
            return;
        }
        m_boxSettings = reply.value(QStringLiteral("settings")).toMap();
        emit boxSettingsChanged();
    });
    return true;
}

// Programme guide (bridge 0.43.0; an older bridge answers "unknown command" and the rows stay hidden)
void BridgeBackend::loadGuideSettings()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("guideSettings"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;
        m_guideSettings = reply.value(QStringLiteral("guide")).toMap();
        emit guideSettingsChanged();
    });
}

// SECURITY-CRITICAL (human review): the bridge writes EPG Import's on/off and time (nothing else of
// it) and our daily IPTV refresh setting; it refuses anything but true/false and "HH:MM".
bool BridgeBackend::setGuideSetting(bool on, const QString &time)
{
    if (!m_client.isReady())
        return false;
    qCInfo(lcBackend) << "Programme guide update" << (on ? "on" : "off") << "at" << time;
    m_client.request(QStringLiteral("guideSettingSet"), { { QStringLiteral("on"), on }, { QStringLiteral("time"), time } },
                     [this](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Programme guide setting refused:" << reply.value(QStringLiteral("error")).toString();
            return;
        }
        m_guideSettings = reply.value(QStringLiteral("guide")).toMap();
        emit guideSettingsChanged();
    });
    return true;
}

bool BridgeBackend::guideUpdateNow()
{
    if (!m_client.isReady())
        return false;
    qCInfo(lcBackend) << "Programme guide: Update now";
    m_client.request(QStringLiteral("guideUpdateNow"), {}, [this](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Update now refused:" << reply.value(QStringLiteral("error")).toString();
            return;
        }
        m_guideSettings = reply.value(QStringLiteral("guide")).toMap();
        emit guideSettingsChanged();
    });
    return true;
}

// Enigma2's timers (timers.py; an older bridge answers "unknown command" and "loaded" stays false)
void BridgeBackend::loadTimers()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("timers"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;
        m_timers = { { QStringLiteral("loaded"), true },
                     { QStringLiteral("timers"), reply.value(QStringLiteral("timers")) },
                     { QStringLiteral("drive"), reply.value(QStringLiteral("drive")) },
                     { QStringLiteral("margins"), reply.value(QStringLiteral("margins")) } };
        emit timersChanged();
    });
}

// The box reads its drives in the background and answers "reading" until it is done (recordings.py). The list
// from before stays on screen meanwhile.
void BridgeBackend::loadRecordings(bool fresh)
{
    const auto noAnswer = [this] {
        m_recordings.insert(QStringLiteral("reading"), false);
        m_recordings.insert(QStringLiteral("failed"), true);
        emit recordingsChanged();
    };
    if (!m_client.isReady()) {
        noAnswer();
        return;
    }
    m_client.request(QStringLiteral("recordings"), { { QStringLiteral("fresh"), fresh } }, [this, noAnswer](const QVariantMap &reply) {
        if (failed(reply)) {
            noAnswer();
            return;
        }
        if (reply.contains(QStringLiteral("recordings"))) {
            m_recordings.clear();
            for (const char *key : { "reading", "silent", "recordings", "deleted", "days", "drive", "more" })
                m_recordings.insert(QLatin1String(key), reply.value(QLatin1String(key)));
            m_recordings.insert(QStringLiteral("loaded"), true);
        } else {
            m_recordings.insert(QStringLiteral("reading"), true);
            m_recordings.remove(QStringLiteral("failed"));
        }
        emit recordingsChanged();
    });
}

void BridgeBackend::loadRecordingInfo(const QString &id)
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("recordingInfo"), { { QStringLiteral("recording"), id } }, [this, id](const QVariantMap &reply) {
        if (!failed(reply))
            emit recordingInfo(id, reply.value(QStringLiteral("text")).toString());
    });
}

// SECURITY-CRITICAL: the box checks everything (recordings_delete.py). What touches the drive answers "working" and
// ends with the event recordingDone.
bool BridgeBackend::recordingRequest(const QString &what, const QString &id, bool stop)
{
    static const QHash<QString, QString> requests { { QStringLiteral("delete"), QStringLiteral("recordingDelete") },
        { QStringLiteral("restore"), QStringLiteral("recordingRestore") }, { QStringLiteral("erase"), QStringLiteral("recordingErase") },
        { QStringLiteral("stop"), QStringLiteral("recordingStop") } };
    if (!m_client.isReady() || !requests.contains(what))
        return false;
    m_client.request(requests.value(what), { { QStringLiteral("recording"), id }, { QStringLiteral("stop"), stop } }, [this, what, id](const QVariantMap &reply) {
        const QString error = reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString();
        if (!error.isEmpty() || !reply.value(QStringLiteral("working")).toBool())
            emit recordingDone(what, id, error);
    });
    return true;
}

// Enigma2's player is a handover like any other screen: our UI steps aside, and comes back when it closes.
bool BridgeBackend::playRecording(const QString &id, bool fromStart)
{
    return askForScreen(QStringLiteral("recordingPlay"),
                        { { QStringLiteral("recording"), id }, { QStringLiteral("fromStart"), fromStart } }, QStringLiteral("player"));
}

// SECURITY-CRITICAL (human review): see Backend.h. Titles and channels are not logged.
bool BridgeBackend::timerRequest(const QString &what, const QVariantMap &fields)
{
    static const QHash<QString, QString> kinds {
        { QStringLiteral("add"), QStringLiteral("timerAdd") }, { QStringLiteral("change"), QStringLiteral("timerChange") },
        { QStringLiteral("delete"), QStringLiteral("timerDelete") }, { QStringLiteral("stop"), QStringLiteral("timerStop") },
        { QStringLiteral("turn"), QStringLiteral("timerTurn") }, { QStringLiteral("skip"), QStringLiteral("timerSkip") } };
    if (!m_client.isReady() || !kinds.contains(what))
        return false;
    qCInfo(lcBackend) << "Timer:" << what;
    m_client.request(kinds.value(what), fields, [this, what](const QVariantMap &reply) {
        QVariantMap answer = reply;
        const bool ok = !failed(reply);
        if (reply.isEmpty())
            answer.insert(QStringLiteral("error"), QStringLiteral("no answer"));
        if (!ok)
            qCWarning(lcBackend) << "Timer" << what << "refused:" << answer.value(QStringLiteral("error")).toString();
        loadTimers();   // also when the answer got lost: the list then shows what really happened
        emit timerDone(what, ok, answer);
    });
    return true;
}

// The box's network (network.py; an older bridge answers "unknown type" and the page is not offered)
void BridgeBackend::loadNetwork()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("networkInfo"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;
        m_network = reply;
        m_network.insert(QStringLiteral("loaded"), true);
        emit networkChanged();
    });
}

bool BridgeBackend::networkRequest(const QString &what, const QVariantMap &fields)
{
    static const QHash<QString, QString> kinds {
        { QStringLiteral("set"), QStringLiteral("networkSet") }, { QStringLiteral("join"), QStringLiteral("networkJoin") },
        { QStringLiteral("keep"), QStringLiteral("networkKeep") }, { QStringLiteral("undo"), QStringLiteral("networkUndo") },
        { QStringLiteral("restart"), QStringLiteral("networkRestart") }, { QStringLiteral("check"), QStringLiteral("networkCheck") },
        { QStringLiteral("scan"), QStringLiteral("networkScan") } };
    if (!m_client.isReady() || !kinds.contains(what))
        return false;
    qCInfo(lcBackend) << "Network:" << what;   // never the fields: they may hold the Wi-Fi password
    m_client.request(kinds.value(what), fields, [this, what](const QVariantMap &reply) {
        QVariantMap answer = reply;
        const bool ok = !failed(reply);
        if (reply.isEmpty())
            answer.insert(QStringLiteral("error"), QStringLiteral("no answer"));
        if (!ok)
            qCWarning(lcBackend) << "Network" << what << "refused:" << answer.value(QStringLiteral("error")).toString();
        loadNetwork();
        emit networkDone(what, ok, answer);
    });
    return true;
}

// How the tuners are set up (dish.py; an older bridge answers "unknown type" and Enigma2's screens are offered)
void BridgeBackend::takeDish(const QVariantMap &answer)
{
    m_dish = answer;
    m_dish.remove(QStringLiteral("state"));
    m_dish.insert(QStringLiteral("loaded"), true);
    m_dishState = answer.value(QStringLiteral("state")).toMap();
    emit dishChanged();
    emit dishStateChanged();
}

void BridgeBackend::loadDish()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("dishInfo"), {}, [this](const QVariantMap &reply) {
        if (!failed(reply))
            takeDish(reply);
    });
}

bool BridgeBackend::dishRequest(const QString &what, const QVariantMap &fields)
{
    static const QHash<QString, QString> kinds {
        { QStringLiteral("lists"), QStringLiteral("dishLists") }, { QStringLiteral("transponders"), QStringLiteral("dishTransponders") },
        { QStringLiteral("test"), QStringLiteral("dishTest") }, { QStringLiteral("finder"), QStringLiteral("dishFinder") },
        { QStringLiteral("stop"), QStringLiteral("dishStop") }, { QStringLiteral("save"), QStringLiteral("dishSave") },
        { QStringLiteral("putBack"), QStringLiteral("dishPutBack") }, { QStringLiteral("scanPlaces"), QStringLiteral("dishScanPlaces") },
        { QStringLiteral("scan"), QStringLiteral("dishScan") } };
    if (!m_client.isReady() || !kinds.contains(what))
        return false;
    m_client.request(kinds.value(what), fields, [this, what](const QVariantMap &reply) {
        QVariantMap answer = reply;
        const bool ok = !failed(reply);
        if (reply.isEmpty())
            answer.insert(QStringLiteral("error"), QStringLiteral("no answer"));
        if (!ok)
            qCWarning(lcBackend) << "Dish" << what << "refused:" << answer.value(QStringLiteral("error")).toString();
        if (ok && answer.contains(QStringLiteral("tuners")))   // save and put back answer with the new setup
            takeDish(answer);
        emit dishDone(what, ok, answer);
    });
    return true;
}

void BridgeBackend::endHandover()
{
    if (m_handover.isEmpty())
        return;
    m_client.request(QStringLiteral("handoverEnd"), {}, [](const QVariantMap &) {});
    setHandover(QString());
}

void BridgeBackend::handoverKey(const QString &action)
{
    if (m_handover.isEmpty() || action.isEmpty())
        return;
    m_client.request(QStringLiteral("key"), { { QStringLiteral("key"), action } }, [](const QVariantMap &) {});
}

void BridgeBackend::shutdown()
{
    m_uiStopping = true;
    m_uiStartup.stop();
    m_remote.close();  // Release the kernel grab BEFORE Enigma2 takes control again.
    if (m_config.onBox && m_client.isReady()) {
        // app.exec() has ended: briefly run events to flush and acknowledge release.
        QEventLoop wait;
        QTimer timeout;
        timeout.setSingleShot(true);
        connect(&timeout, &QTimer::timeout, &wait, &QEventLoop::quit);
        m_client.request(QStringLiteral("uiRelease"), {}, [guard = QPointer<QEventLoop>(&wait)](const QVariantMap &) {
            if (guard)
                guard->quit();
        });
        timeout.start(1000);
        wait.exec();
    }
    m_client.close();
}

void BridgeBackend::acquireUi()
{
    m_client.request(QStringLiteral("uiAcquire"), {}, [this](const QVariantMap &reply) {
        if (m_uiStopping)
            return;
        if (failed(reply) || !reply.value(QStringLiteral("ok")).toBool()) {
            failUi(QStringLiteral("Cannot acquire remote: ") + reply.value(QStringLiteral("error")).toString());
            return;
        }
        if (!m_remote.open()) {
            failUi(QStringLiteral("Exclusive remote grab failed"));
            return;
        }
        m_client.request(QStringLiteral("uiReady"), {}, [this](const QVariantMap &ready) {
            if (m_uiStopping)
                return;
            if (failed(ready) || !ready.value(QStringLiteral("ready")).toBool()) {
                failUi(QStringLiteral("Bridge did not confirm remote ownership"));
                return;
            }
            m_uiStartup.stop();
            qCInfo(lcBackend) << "UI remote ownership ready";
        });
    });
}

void BridgeBackend::failUi(const QString &reason)
{
    if (m_uiStopping)
        return;
    m_uiStopping = true;
    m_uiStartup.stop();
    m_remote.close();
    qCCritical(lcBackend) << reason << "- returning control to Enigma2";
    // The normal shutdown path releases ownership; a crash releases it via socket closure.
    QCoreApplication::exit(42);
}

bool BridgeBackend::restartUi()
{
    if (!m_config.onBox || m_uiStopping)
        return false;
    // Same clean way out as a restart after an update: the remote is let go first. Exit 43 (not 42):
    // nonameos-try starts the UI again at once, by hand starts too, without the box's start script.
    qCInfo(lcBackend) << "Restarting the interface for a new start setting";
    m_uiStopping = true;
    m_uiStartup.stop();
    m_remote.close();
    QCoreApplication::exit(43);
    return true;
}

void BridgeBackend::loadTracks()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("tracks"), {}, [this](const QVariantMap &reply) {
        QVariantMap tracks;
        if (failed(reply)) {
            // An older bridge (before 0.9.0) does not know "tracks"
            tracks = { { QStringLiteral("loaded"), true }, { QStringLiteral("available"), false } };
        } else {
            tracks = reply;
            tracks.remove(QStringLiteral("type"));
            tracks.remove(QStringLiteral("id"));
            tracks.insert(QStringLiteral("loaded"), true);
            tracks.insert(QStringLiteral("available"), reply.value(QStringLiteral("playing")).toBool());
        }
        if (tracks == m_tracks)
            return;
        m_tracks = tracks;
        emit tracksChanged();
    });
}

bool BridgeBackend::setAudioTrack(int index)
{
    if (!m_client.isReady())
        return false;
    m_client.request(QStringLiteral("setAudio"), { { QStringLiteral("index"), index } }, [this, index](const QVariantMap &reply) {
        if (failed(reply))
            qCWarning(lcBackend) << "Audio track" << index + 1 << "refused:" << reply.value(QStringLiteral("error")).toString();
        else
            qCInfo(lcBackend) << "Audio track" << index + 1;
        loadTracks();
    });
    return true;
}

bool BridgeBackend::setSubtitle(int index)
{
    if (!m_client.isReady())
        return false;
    m_client.request(QStringLiteral("setSubtitle"), { { QStringLiteral("index"), index } }, [this, index](const QVariantMap &reply) {
        if (failed(reply))
            qCWarning(lcBackend) << "Subtitle" << index + 1 << "refused:" << reply.value(QStringLiteral("error")).toString();
        else if (index < 0)
            qCInfo(lcBackend) << "Subtitles off";
        else
            qCInfo(lcBackend) << "Subtitle" << index + 1;
        loadTracks();
    });
    return true;
}

void BridgeBackend::loadBoxInfo()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("boxInfo"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;   // an older bridge (before 0.10.0): About says it needs the bridge
        QVariantMap info = reply;
        info.remove(QStringLiteral("type"));
        info.remove(QStringLiteral("id"));
        m_boxInfo = info;
        emit boxInfoChanged();
    });
}

// Box health app: one request at a time. Every request gets its answer (or a timeout / lost link
// answer) from BridgeClient, so the flag always clears; a slow box just skips a tick.
void BridgeBackend::loadBoxHealth(bool withProcesses)
{
    if (!m_client.isReady() || m_boxHealthAsked)
        return;
    m_boxHealthAsked = true;
    QVariantMap params;
    if (withProcesses)
        params.insert(QStringLiteral("processes"), true);
    m_client.request(QStringLiteral("boxHealth"), params, [this](const QVariantMap &reply) {
        m_boxHealthAsked = false;
        if (failed(reply))
            return;   // an older bridge (before 0.35.0): the app says it needs the bridge
        QVariantMap info = reply;
        info.remove(QStringLiteral("type"));
        info.remove(QStringLiteral("id"));
        m_boxHealth = info;
        emit boxHealthChanged();
    });
}

// SECURITY-CRITICAL (human review): setup wizard password step. The password goes only to the
// bridge on 127.0.0.1 and is never logged here; the bridge refuses it unless this UI holds the remote.
void BridgeBackend::loadSecurity()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("securityStatus"), {}, [this](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Password step: box status not available (bridge older than 0.14.0?)";
            return;
        }
        QVariantMap status = reply;
        status.remove(QStringLiteral("type"));
        status.remove(QStringLiteral("id"));
        m_security = status;
        qCInfo(lcBackend) << "Password step status: test mode" << status.value(QStringLiteral("testMode")).toBool()
                          << "password set" << status.value(QStringLiteral("passwordSet")).toBool();
        emit securityChanged();
    });
}

bool BridgeBackend::applySecurity(const QString &password, bool webLogin, bool ssh, bool telnetFtp)
{
    if (!m_client.isReady() || m_securityPending) {
        qCWarning(lcBackend) << "Password step refused: no bridge connection, or another change is still running";
        return false;
    }
    QVariantMap params = { { QStringLiteral("webLogin"), webLogin }, { QStringLiteral("ssh"), ssh },
                           { QStringLiteral("telnetFtp"), telnetFtp } };
    if (!password.isEmpty())
        params.insert(QStringLiteral("password"), password);
    qCInfo(lcBackend) << "Password step: sending, password" << (password.isEmpty() ? "kept" : "new")
                      << "web login" << webLogin << "SSH" << ssh << "telnet/FTP" << telnetFtp;
    sendSecurity(params);
    return true;
}

// SECURITY-CRITICAL (human review): the "Telnet and FTP" row in Settings. Only that switch is sent, so
// the password, the web login and SSH stay as they are.
bool BridgeBackend::setTelnetFtp(bool on)
{
    if (!m_client.isReady() || m_securityPending) {
        qCWarning(lcBackend) << "Telnet and FTP switch refused: no bridge connection, or another change is still running";
        return false;
    }
    qCInfo(lcBackend) << "Telnet and FTP:" << (on ? "on" : "off");
    sendSecurity({ { QStringLiteral("telnetFtp"), on } });
    return true;
}

void BridgeBackend::sendSecurity(const QVariantMap &params)
{
    m_securityPending = true;
    m_client.request(QStringLiteral("securitySet"), params, [this](const QVariantMap &reply) {
        m_securityPending = false;   // also after a lost connection or 10 s without an answer
        if (failed(reply)) {
            const QString error = reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString();
            qCWarning(lcBackend) << "Security settings failed:" << error;
            emit securityApplied(false, false, error);
            return;
        }
        const bool test = reply.value(QStringLiteral("testMode")).toBool();
        qCInfo(lcBackend) << (test ? "Security settings: checked by the box, test mode, nothing changed" : "Security settings: saved on the box");
        emit securityApplied(true, test, QString());
        loadSecurity();
    });
}

// SECURITY-CRITICAL (human review): software update. The bridge decides what may be installed (our
// installed packages from our signed feed) and accepts check/install/restart only from the UI owner.
QVariantMap BridgeBackend::softwareUpdate() const
{
    if (!m_client.isReady())
        return Backend::softwareUpdate();   // noBridge
    if (m_softwareUpdate.isEmpty())
        return { { QStringLiteral("canCheck"), false }, { QStringLiteral("reason"), QStringLiteral("loading") },
                 { QStringLiteral("installed"), QVariantMap() }, { QStringLiteral("result"), QVariant() } };
    // The bridge keeps the last install result until Enigma2 restarts. An install that needed only
    // the interface and finished before this UI started is already in use: mark it, so the screen
    // does not offer Restart now again.
    QVariantMap result = m_softwareUpdate.value(QStringLiteral("result")).toMap();
    if (result.value(QStringLiteral("kind")).toString() == QLatin1String("install")
        && result.value(QStringLiteral("restart")).toString() == QLatin1String("ui")
        && result.value(QStringLiteral("time")).toLongLong() < kUiStarted) {
        QVariantMap status = m_softwareUpdate;
        result.insert(QStringLiteral("restartDone"), true);
        status.insert(QStringLiteral("result"), result);
        return status;
    }
    return m_softwareUpdate;
}

void BridgeBackend::loadSoftwareUpdate()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("updateStatus"), {}, [this](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Software update: status not available (bridge older than 0.19.0?)";
            m_softwareUpdate = { { QStringLiteral("canCheck"), false }, { QStringLiteral("reason"), QStringLiteral("oldBridge") },
                                 { QStringLiteral("installed"), QVariantMap() }, { QStringLiteral("result"), QVariant() } };
        } else {
            m_softwareUpdate = reply;
            m_softwareUpdate.remove(QStringLiteral("type"));
            m_softwareUpdate.remove(QStringLiteral("id"));
            qCInfo(lcBackend) << "Software update status: can check" << reply.value(QStringLiteral("canCheck")).toBool()
                              << reply.value(QStringLiteral("reason")).toString();
        }
        emit softwareUpdateChanged();
    });
}

void BridgeBackend::loadStore()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("storeStatus"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;   // an older bridge has no store
        QVariantMap store = reply;
        store.remove(QStringLiteral("type"));
        store.remove(QStringLiteral("id"));
        setStore(store);
    });
}

void BridgeBackend::setStore(const QVariantMap &store)
{
    m_storeRaw = store;
    decorateCatalog();
    emit storeChanged();
}

// SECURITY-RELEVANT (human review): each catalog picture the bridge saved and checked is read (on the box) or
// asked for as a data URL (PC), then checked again by StoreImages before it is decoded. The UI shows only
// "image://storeart/..." addresses, never a path.
void BridgeBackend::decorateCatalog()
{
    const QString version = QString::number(m_storeRaw.value(QStringLiteral("catalogTime")).toLongLong());
    QVariantList items = m_storeRaw.value(QStringLiteral("catalog")).toList();
    for (QVariant &entry : items) {
        QVariantMap item = entry.toMap();
        const QString id = item.value(QStringLiteral("id")).toString();
        for (const QString which : { QStringLiteral("tile"), QStringLiteral("preview") }) {
            const QString path = item.value(which).toString();
            const QString key = id + QLatin1Char('-') + which;
            const QString source = path.isEmpty() ? QString() : path + QLatin1Char('#') + version;
            StoreArt &art = m_storeArt[key];
            if (art.source != source) {
                art = StoreArt{ source, QString(), false };
                if (!path.isEmpty() && m_config.onBox && path.startsWith(QLatin1Char('/')))
                    art.url = StoreImages::instance()->addFile(id, which, path, version);
            }
            if (!source.isEmpty() && art.url.isEmpty() && !m_config.onBox && !art.asked) {
                art.asked = true;   // the files are on the box: ask for the picture itself, once
                m_client.request(QStringLiteral("storeArt"), { { QStringLiteral("style"), id }, { QStringLiteral("which"), which } },
                                 [this, id, which, key, source, version](const QVariantMap &reply) {
                    StoreArt &art = m_storeArt[key];
                    if (art.source != source)
                        return;   // a newer catalog came meanwhile
                    art.url = StoreImages::instance()->addDataUrl(id, which, reply.value(QStringLiteral("url")).toString(), version);
                    if (!art.url.isEmpty()) {
                        decorateCatalog();
                        emit storeChanged();
                    }
                });
            }
            item[which + QStringLiteral("Url")] = art.url;
        }
        item.remove(QStringLiteral("tile"));
        item.remove(QStringLiteral("preview"));
        entry = item;
    }
    m_store = m_storeRaw;
    m_store[QStringLiteral("catalog")] = items;
}

// SECURITY-CRITICAL (human review): only a kind and a style id go to the box; it builds the package name.
// The style id travels as "style": "id" is the request number of every bridge message.
void BridgeBackend::storeRequest(const QString &type, const QVariantMap &params)
{
    m_client.request(type, params, [this, type, params](const QVariantMap &reply) {
        if (failed(reply)) {
            const QString error = reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString();
            qCWarning(lcBackend) << "Store:" << type << "refused:" << error;
            emit storeRefused(error);
            return;
        }
        qCInfo(lcBackend) << "Store:" << type << params.value(QStringLiteral("style")).toString() << "accepted";
    });
}

bool BridgeBackend::storeList()
{
    if (!m_client.isReady())
        return false;
    storeRequest(QStringLiteral("storeList"), {});
    return true;
}

bool BridgeBackend::storeInstall(const QString &kind, const QString &id)
{
    if (!m_client.isReady())
        return false;
    storeRequest(QStringLiteral("storeInstall"), { { QStringLiteral("kind"), kind }, { QStringLiteral("style"), id } });
    return true;
}

bool BridgeBackend::storePreview(const QString &id)
{
    if (!m_client.isReady())
        return false;
    storeRequest(QStringLiteral("storePreview"), { { QStringLiteral("style"), id } });
    return true;
}

bool BridgeBackend::storeRemove(const QString &kind, const QString &id)
{
    if (!m_client.isReady())
        return false;
    storeRequest(QStringLiteral("storeRemove"), { { QStringLiteral("kind"), kind }, { QStringLiteral("style"), id } });
    return true;
}

// ---- User feeds in the Store (bridge plugins.py) ----
// SECURITY-CRITICAL (human review): only a feed number, a package name the box listed and the extra
// packages the box itself named go back to it; the box checks all of them again. The feed number travels as
// "feed": "id" is the request number of every bridge message.
void BridgeBackend::loadPluginStore()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("pluginsStatus"), {}, [this](const QVariantMap &reply) {
        if (failed(reply)) {
            if (!reply.isEmpty() && m_pluginStore.isEmpty()) {   // an older bridge has no user feeds
                m_pluginStore = { { QStringLiteral("supported"), false } };
                emit pluginStoreChanged();
            }
            return;
        }
        QVariantMap status = reply;
        status.remove(QStringLiteral("type"));
        status.remove(QStringLiteral("id"));
        m_pluginStore = status;
        emit pluginStoreChanged();
    });
}

bool BridgeBackend::listStorePlugins(const QString &query, const QString &section, int page)
{
    if (!m_client.isReady())
        return false;
    m_client.request(QStringLiteral("pluginsList"),
                     { { QStringLiteral("query"), query.left(40) }, { QStringLiteral("section"), section.left(40) },
                       { QStringLiteral("page"), qMax(0, page) } },
                     [this, query, section](const QVariantMap &reply) {
        if (failed(reply)) {
            emit pluginStoreRefused(reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString());
            return;
        }
        QVariantMap answer = reply;
        answer.remove(QStringLiteral("type"));
        answer.remove(QStringLiteral("id"));
        answer[QStringLiteral("query")] = query;   // the screen drops an answer for an older search
        answer[QStringLiteral("section")] = section;
        emit pluginsListed(answer);
    });
    return true;
}

void BridgeBackend::pluginRequest(const QString &type, const QVariantMap &params)
{
    m_client.request(type, params, [this, type](const QVariantMap &reply) {
        if (failed(reply)) {
            const QString error = reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString();
            qCWarning(lcBackend) << "Plugins:" << type << "refused:" << error;
            emit pluginStoreRefused(error);
            return;
        }
        qCInfo(lcBackend) << "Plugins:" << type << "accepted";
    });
}

bool BridgeBackend::addPluginFeed(const QString &url)
{
    if (!m_client.isReady())
        return false;
    pluginRequest(QStringLiteral("pluginsFeedAdd"), { { QStringLiteral("url"), url.trimmed().left(300) } });
    return true;
}

bool BridgeBackend::setPluginFeed(int feed, const QString &what, bool value)
{
    if (!m_client.isReady() || (what != QLatin1String("on") && what != QLatin1String("ask")))
        return false;
    pluginRequest(QStringLiteral("pluginsFeedSet"), { { QStringLiteral("feed"), feed }, { what, value } });
    return true;
}

bool BridgeBackend::removePluginFeed(int feed)
{
    if (!m_client.isReady())
        return false;
    pluginRequest(QStringLiteral("pluginsFeedRemove"), { { QStringLiteral("feed"), feed } });
    return true;
}

bool BridgeBackend::checkPluginFeeds()
{
    if (!m_client.isReady())
        return false;
    pluginRequest(QStringLiteral("pluginsCheck"), {});
    return true;
}

bool BridgeBackend::installStorePlugin(int feed, const QString &name, bool confirm, const QStringList &extras)
{
    if (!m_client.isReady())
        return false;
    pluginRequest(QStringLiteral("pluginsInstall"), { { QStringLiteral("feed"), feed }, { QStringLiteral("name"), name },
                                                       { QStringLiteral("confirm"), confirm },
                                                       { QStringLiteral("extras"), QVariant(extras) } });
    return true;
}

bool BridgeBackend::removeStorePlugin(const QString &name)
{
    if (!m_client.isReady())
        return false;
    pluginRequest(QStringLiteral("pluginsRemove"), { { QStringLiteral("name"), name } });
    return true;
}

void BridgeBackend::updateRequest(const QString &type)
{
    m_client.request(type, {}, [this, type](const QVariantMap &reply) {
        if (failed(reply)) {
            const QString error = reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString();
            qCWarning(lcBackend) << "Software update:" << type << "refused:" << error;
            if (type == QLatin1String("updateRestart"))
                m_updateRestartAsked = false;   // no restart coming: a lost bridge is a real failure again
            emit softwareUpdateRefused(error);
            loadSoftwareUpdate();
            return;
        }
        qCInfo(lcBackend) << "Software update:" << type << "accepted";
    });
}

bool BridgeBackend::checkForUpdates()
{
    if (!m_client.isReady())
        return false;
    updateRequest(QStringLiteral("updateCheck"));
    return true;
}

bool BridgeBackend::installUpdates()
{
    if (!m_client.isReady())
        return false;
    updateRequest(QStringLiteral("updateInstall"));
    return true;
}

// SECURITY-CRITICAL (human review): only on or off is sent; the bridge picks the folder itself.
bool BridgeBackend::setEarlyUpdates(bool on)
{
    if (!m_client.isReady())
        return false;
    m_client.request(QStringLiteral("updateEarly"), { { QStringLiteral("on"), on } }, [this, on](const QVariantMap &reply) {
        if (failed(reply)) {
            const QString error = reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString();
            qCWarning(lcBackend) << "Software update: early updates" << (on ? "on" : "off") << "refused:" << error;
            emit softwareUpdateRefused(error);
        } else {
            qCInfo(lcBackend) << "Software update: early updates" << (on ? "on" : "off");
        }
        loadSoftwareUpdate();
    });
    return true;
}

bool BridgeBackend::restartAfterUpdate()
{
    const QVariantMap result = m_softwareUpdate.value(QStringLiteral("result")).toMap();
    const QString need = result.value(QStringLiteral("restart")).toString();
    if (need == QLatin1String("enigma2") && m_client.isReady()) {
        // The bridge restarts Enigma2; losing it ends this UI (exit 42) and the box's start
        // script starts it again once the new bridge listens.
        qCInfo(lcBackend) << "Software update: asking the box to restart its TV software";
        m_updateRestartAsked = true;
        updateRequest(QStringLiteral("updateRestart"));
        return true;
    }
    if (need == QLatin1String("ui") && m_config.onBox && !m_uiStopping) {
        // Exit 43 = "start me again" for nonameos-try, which starts the new version at once. Not 42:
        // the box's start script would count that as a failure (it gives up after 3 in 10 minutes).
        qCInfo(lcBackend) << "Software update: restarting the interface for the new version";
        m_uiStopping = true;
        m_uiStartup.stop();
        m_remote.close();
        QCoreApplication::exit(43);
        return true;
    }
    return false;
}

void BridgeBackend::loadTunerSetup()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("tunerSetup"), {}, [this](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Dish step: tuner setup not available (bridge older than 0.15.0?)";
            return;
        }
        m_tunerSetup = { { QStringLiteral("tuners"), reply.value(QStringLiteral("tuners")) } };
        qCInfo(lcBackend) << "Dish step: tuners" << reply.value(QStringLiteral("tuners")).toList().size();
        emit tunerSetupChanged();
    });
}

void BridgeBackend::loadServiceCounts()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("serviceCounts"), {}, [this](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Scan step: channel counts not available (bridge older than 0.17.0?)";
            return;
        }
        m_serviceCounts = { { QStringLiteral("tv"), reply.value(QStringLiteral("tv")).toInt() },
                            { QStringLiteral("radio"), reply.value(QStringLiteral("radio")).toInt() } };
        qCInfo(lcBackend) << "Scan step: channels from tuners" << m_serviceCounts.value(QStringLiteral("tv")).toInt()
                          << "TV," << m_serviceCounts.value(QStringLiteral("radio")).toInt() << "radio";
        emit serviceCountsChanged();
    });
}

// Asked once a second by the signal step: logs only when it fails, never each answer
void BridgeBackend::loadTunerSignal()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("tunerSignal"), {}, [this](const QVariantMap &reply) {
        if (failed(reply)) {
            if (!m_tunerSignal.isEmpty() || reply.isEmpty())
                return;
            qCWarning(lcBackend) << "Signal step: tuner signal not available (bridge older than 0.16.0?)";
            m_tunerSignal = { { QStringLiteral("source"), QStringLiteral("unknown") } };
            emit tunerSignalChanged();
            return;
        }
        QVariantMap signal = reply;
        signal.remove(QStringLiteral("type"));
        signal.remove(QStringLiteral("id"));
        if (signal == m_tunerSignal)
            return;
        m_tunerSignal = signal;
        emit tunerSignalChanged();
    });
}

void BridgeBackend::loadAv()
{
    if (!m_client.isReady())
        return;
    m_client.request(QStringLiteral("avSettings"), {}, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;   // an older bridge (before 0.11): the section stays hidden
        QVariantMap av = reply;
        av.remove(QStringLiteral("type"));
        av.remove(QStringLiteral("id"));
        m_av = av;
        emit avChanged();
    });
}

// Every change is followed by a fresh read, so the screen always shows what the box really has.
void BridgeBackend::avRequest(const QString &type, const QVariantMap &params)
{
    m_client.request(type, params, [this, type, params](const QVariantMap &reply) {
        if (failed(reply))
            qCWarning(lcBackend) << type << "refused:" << reply.value(QStringLiteral("error")).toString();
        loadAv();
    });
}

bool BridgeBackend::previewVideoMode(const QString &mode, const QString &rate, bool remember)
{
    if (!m_client.isReady())
        return false;
    qCInfo(lcBackend) << "Picture mode preview" << mode << rate << (remember ? "" : "(wizard's first try)");
    QVariantMap params { { QStringLiteral("mode"), mode }, { QStringLiteral("rate"), rate } };
    if (!remember)
        params.insert(QStringLiteral("remember"), false);   // bridge 0.29.0; older bridges ignore it
    avRequest(QStringLiteral("avPreview"), params);
    return true;
}

void BridgeBackend::keepVideoMode()
{
    if (m_client.isReady())
        avRequest(QStringLiteral("avKeep"), {});
}

void BridgeBackend::revertVideoMode()
{
    if (m_client.isReady())
        avRequest(QStringLiteral("avRevert"), {});
}

bool BridgeBackend::rescueVideoMode()
{
    if (!m_client.isReady())
        return false;
    qCWarning(lcBackend) << "Picture rescue: asking the box for 720p";
    avRequest(QStringLiteral("avRescue"), {});
    return true;
}

bool BridgeBackend::setAv(const QString &key, const QVariant &value)
{
    if (!m_client.isReady())
        return false;
    avRequest(QStringLiteral("avSet"), { { QStringLiteral("key"), key }, { QStringLiteral("value"), value } });
    return true;
}

void BridgeBackend::volumeRequest(const QString &type, const QVariantMap &params)
{
    if (!m_client.isReady())
        return;
    m_client.request(type, params, [this](const QVariantMap &reply) {
        if (failed(reply))
            return;   // an older bridge (before 0.12): no volume bar
        m_volume = { { QStringLiteral("level"), reply.value(QStringLiteral("level")) },
                     { QStringLiteral("muted"), reply.value(QStringLiteral("muted")) } };
        emit volumeChanged();
        emit volumeShown();
    });
}

void BridgeBackend::changeVolume(int step)
{
    volumeRequest(QStringLiteral("volumeStep"), { { QStringLiteral("step"), step > 0 ? 1 : -1 } });
}

void BridgeBackend::toggleMute()
{
    volumeRequest(QStringLiteral("volumeMute"), {});
}

bool BridgeBackend::iptvAvailable() const
{
    if (!m_client.isReady())
        return false;
    const QStringList parts = m_bridgeVersion.split(QLatin1Char('.'));
    const int major = parts.value(0).toInt(), minor = parts.value(1).toInt();
    return major > 0 || minor >= 22;
}

// SECURITY-CRITICAL (human review): IPTV requests go to the bridge as they are. The new-account
// request carries the password (typed by the viewer, sent once over the signed-in local connection);
// BridgeClient never logs what it sends.
bool BridgeBackend::iptvCall(const QString &type, const QVariantMap &params, const IptvReply &done)
{
    if (!m_client.isReady())
        return false;
    // The bridge accepts new accounts only from the UI on the box (STRICT_OWNER). A UI on the PC
    // (developer mode, over the network without encryption) never sends the password at all.
    if (type == QLatin1String("iptvAccountAdd") && !m_config.onBox) {
        qCWarning(lcBackend) << "IPTV account not sent: only the UI on the box can add accounts";
        QTimer::singleShot(0, this, [done] {
            done({ { QStringLiteral("type"), QStringLiteral("error") }, { QStringLiteral("error"), QStringLiteral("not UI owner") } });
        });
        return true;
    }
    m_client.request(type, params, done);
    return true;
}

// ---- Rescue and My apps (bridge 0.33.0) ----

// SECURITY-RELEVANT (human review with bridge handover.py): asks the box to close the Enigma2 screens
// above the one the handover started from. The UI comes back with its answer (handoverEnded), or
// after m_rescueWait without one.
void BridgeBackend::rescueHandover()
{
    if (m_handover.isEmpty())
        return;
    qCWarning(lcBackend) << "Rescue asked for during" << m_handover;
    if (!m_client.isReady()) {
        setHandover(QString());
        emit handoverStuck();
        return;
    }
    m_rescueWait.start();
    m_client.request(QStringLiteral("handoverEnd"), { { QStringLiteral("force"), true } }, [this](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Rescue refused:" << (reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString());
            m_rescueWait.stop();
            setHandover(QString());
            emit handoverStuck();
        }
    });
}

bool BridgeBackend::pluginsAvailable() const
{
    if (!m_client.isReady())
        return false;
    const QStringList parts = m_bridgeVersion.split(QLatin1Char('.'));
    const int major = parts.value(0).toInt(), minor = parts.value(1).toInt();
    return major > 0 || minor >= 33;
}

void BridgeBackend::loadPlugins()
{
    if (!pluginsAvailable())
        return;
    m_client.request(QStringLiteral("plugins"), {}, [this](const QVariantMap &reply) {
        if (failed(reply)) {
            qCWarning(lcBackend) << "Plugin list not read:" << reply.value(QStringLiteral("error")).toString();
            if (!pluginsLoaded())
                setPlugins({}, true);
            return;
        }
        m_pluginList = reply.value(QStringLiteral("plugins")).toList();
        QStringList ask;
        for (const QVariant &entry : m_pluginList) {
            const QVariantMap plugin = entry.toMap();
            const QString id = plugin.value(QStringLiteral("id")).toString();
            if (plugin.value(QStringLiteral("hasIcon")).toBool() && !m_pluginIcons.contains(id))
                ask.append(id);
        }
        qCInfo(lcBackend) << "Plugins:" << m_pluginList.size() << "listed," << ask.size() << "icons to read";
        publishPlugins();
        loadPluginIcons(ask);
    });
}

// Icons in batches (the bridge takes 50 ids; 20 with the pictures inside, for the PC); each decoded once
void BridgeBackend::loadPluginIcons(QStringList ids)
{
    if (ids.isEmpty())
        return;
    const int batch = m_config.onBox ? 50 : 20;
    const QStringList now = ids.mid(0, batch);
    const QStringList later = ids.mid(batch);
    QVariantMap params{ { QStringLiteral("ids"), QVariant(now) } };
    if (!m_config.onBox)
        params[QStringLiteral("data")] = true;   // the files are on the box, not on this PC
    m_client.request(QStringLiteral("pluginIcons"), params, [this, now, later](const QVariantMap &reply) {
        const QVariantMap icons = reply.value(QStringLiteral("icons")).toMap();
        int used = 0;
        for (const QString &id : now) {
            const QString value = icons.value(id).toString();
            QString url;
            if (value.startsWith(QLatin1String("data:")))
                url = AppIconImages::instance()->addDataUrl(id, value);
            else if (m_config.onBox && value.startsWith(QLatin1Char('/')))
                url = AppIconImages::instance()->addFile(id, value);
            m_pluginIcons.insert(id, url);   // "" too: never asked again
            used += url.isEmpty() ? 0 : 1;
        }
        qCInfo(lcBackend) << "Plugin icons:" << now.size() << "asked," << used << "usable";
        publishPlugins();
        loadPluginIcons(later);
    });
}

void BridgeBackend::publishPlugins()
{
    QVariantList list;
    for (const QVariant &entry : m_pluginList) {
        QVariantMap plugin = entry.toMap();
        const QString id = plugin.value(QStringLiteral("id")).toString();
        plugin[QStringLiteral("icon")] = m_pluginIcons.value(id);
        plugin[QStringLiteral("tint")] = AppIconImages::instance()->tint(id);
        plugin.remove(QStringLiteral("hasIcon"));
        if (!m_pluginTiles.contains(id))   // each picture read once
            m_pluginTiles.insert(id, tileFor(id, plugin.value(QStringLiteral("folder")).toString(),
                                             m_config.onBox ? plugin : QVariantMap()));   // the files are on the box
        plugin.insert(m_pluginTiles.value(id));
        list.append(plugin);
    }
    setPlugins(list, true);
}

bool BridgeBackend::openPlugin(const QString &id)
{
    const QString name = pluginName(id);
    if (name.isEmpty()) {
        qCWarning(lcBackend) << "Plugin not opened: not in the list";
        return false;
    }
    return askForScreen(QStringLiteral("pluginOpen"), { { QStringLiteral("plugin"), id } }, name);
}
