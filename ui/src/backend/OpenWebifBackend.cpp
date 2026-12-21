#include "backend/OpenWebifBackend.h"

#include "logging/Log.h"

#include <QDateTime>
#include <QEventLoop>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QUrl>

namespace {
constexpr int kTimeoutMs = 8000;
constexpr qint64 kEpgRetrySecs = 60;   // never ask the box for the same EPG more often
constexpr int kEpgCheckMs = 30000;
constexpr int kRetryMs = 15000;   // box not reachable: try again this often

QVariantMap emptyNowNext()
{
    return { { QStringLiteral("now"), QVariantMap() }, { QStringLiteral("next"), QVariantMap() } };
}

// OpenWebif sends EPG text HTML-escaped ("d&#x27;Afrique"): turn it back into plain text.
QString unescapeHtml(QString text)
{
    if (!text.contains(QLatin1Char('&')))
        return text;
    static const QRegularExpression numeric(QStringLiteral("&#(x?)([0-9a-fA-F]+);"));
    QString out;
    qsizetype last = 0;
    for (auto it = numeric.globalMatch(text); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        bool ok = false;
        const uint code = m.captured(2).toUInt(&ok, m.captured(1).isEmpty() ? 10 : 16);
        out += text.mid(last, m.capturedStart() - last);
        out += ok ? QString::fromUcs4(reinterpret_cast<const char32_t *>(&code), 1) : m.captured();
        last = m.capturedEnd();
    }
    out += text.mid(last);
    out.replace(QStringLiteral("&quot;"), QStringLiteral("\""));
    out.replace(QStringLiteral("&apos;"), QStringLiteral("'"));
    out.replace(QStringLiteral("&lt;"), QStringLiteral("<"));
    out.replace(QStringLiteral("&gt;"), QStringLiteral(">"));
    out.replace(QStringLiteral("&amp;"), QStringLiteral("&"));   // last, so "&amp;lt;" stays "&lt;"
    return out;
}

// OpenWebif event -> programme map. Channels without info come as "N/A" at time 0.
QVariantMap programme(const QVariantMap &event)
{
    const qint64 start = event.value(QStringLiteral("begin_timestamp")).toLongLong();
    if (start <= 0)
        return {};
    QString description = event.value(QStringLiteral("longdesc")).toString().trimmed();
    if (description.isEmpty())
        description = event.value(QStringLiteral("shortdesc")).toString().trimmed();
    return {
        { QStringLiteral("title"), unescapeHtml(event.value(QStringLiteral("title")).toString()) },
        { QStringLiteral("start"), start },
        { QStringLiteral("end"), start + event.value(QStringLiteral("duration_sec")).toLongLong() },
        { QStringLiteral("description"), unescapeHtml(description) },
    };
}

// Enigma2 service flags: 64 = marker (a title line in a bouquet, not a channel).
bool isMarker(const QString &ref)
{
    return ref.section(QLatin1Char(':'), 1, 1).toInt() & 64;
}
}

OpenWebifBackend::OpenWebifBackend(const Config &config, QObject *parent)
    : Backend(parent)
    , m_config(config)
{
    m_network.setTransferTimeout(kTimeoutMs);
    qCInfo(lcBackend) << (m_config.onBox ? "OpenWebif on this box:" : "OpenWebif box:") << m_config.host << "port" << m_config.webifPort
                      << (m_config.password.isEmpty() ? "without login" : "with login");
    // When a programme ends, screens read again and the next one is fetched.
    m_epgTimer.setInterval(kEpgCheckMs);
    connect(&m_epgTimer, &QTimer::timeout, this, &OpenWebifBackend::checkEpgEnded);
    m_epgTimer.start();
    m_liveTimer.setInterval(3000);
    connect(&m_liveTimer, &QTimer::timeout, this, &OpenWebifBackend::loadLive);
    m_liveTimer.start();
    loadBouquets();
    loadCurrent();
}

void OpenWebifBackend::get(const QString &path, const QString &sRef, const JsonHandler &onDone, const QString &key, bool encoded)
{
    QUrl url;
    url.setScheme(QStringLiteral("http"));
    url.setHost(m_config.host);
    url.setPort(m_config.webifPort);
    url.setPath(path);
    // Service references hold spaces and quotes: encode them fully.
    if (!sRef.isEmpty())
        url.setQuery(key + QLatin1Char('=') + (encoded ? sRef : QString::fromLatin1(QUrl::toPercentEncoding(sRef))));

    QNetworkRequest request(url);
    if (!m_config.password.isEmpty()) {
        const QByteArray login = (m_config.username + QLatin1Char(':') + m_config.password).toUtf8().toBase64();
        request.setRawHeader("Authorization", "Basic " + login);
    }

    QNetworkReply *reply = m_network.get(request);
    connect(reply, &QNetworkReply::finished, this, [this, reply, path, onDone] {
        reply->deleteLater();
        if (reply->error() != QNetworkReply::NoError) {
            qCWarning(lcBackend) << "OpenWebif" << path << "failed:" << reply->errorString();
            setConnected(false);
            onDone({});
            return;
        }
        const QJsonDocument doc = QJsonDocument::fromJson(reply->readAll());
        if (!doc.isObject()) {
            qCWarning(lcBackend) << "OpenWebif" << path << "did not return JSON";
            onDone({});
            return;
        }
        setConnected(true);
        onDone(doc.object().toVariantMap());
    });
}

void OpenWebifBackend::setConnected(bool connected)
{
    if (m_connected == connected && m_unreachable == !connected)
        return;
    m_connected = connected;
    m_unreachable = !connected;
    qCInfo(lcBackend) << (connected ? "Connected to the box" : "Lost the connection to the box");
    emit connectedChanged();
}

void OpenWebifBackend::loadBouquets()
{
    get(QStringLiteral("/api/bouquets"), QString(), [this](const QVariantMap &json) {
        if (json.isEmpty()) {
            // Box off or not on the network yet: keep trying until it answers.
            QTimer::singleShot(kRetryMs, this, [this] {
                loadBouquets();
                loadCurrent();
            });
            return;
        }
        m_bouquets.clear();
        // Each entry is [reference, name].
        const QVariantList list = json.value(QStringLiteral("bouquets")).toList();
        for (const QVariant &entry : list) {
            const QVariantList pair = entry.toList();
            if (pair.size() < 2)
                continue;
            m_bouquets << QVariantMap{
                { QStringLiteral("id"), pair.at(0).toString() },
                { QStringLiteral("name"), pair.at(1).toString() },
                { QStringLiteral("type"), QStringLiteral("tv") },
                { QStringLiteral("count"), -1 },   // unknown until its channels load
            };
        }
        qCInfo(lcBackend) << "Loaded" << m_bouquets.size() << "bouquets";
        notifyDataChanged();
    });
}

void OpenWebifBackend::loadCurrent()
{
    get(QStringLiteral("/api/getcurrent"), QString(), [this](const QVariantMap &json) {
        // getcurrent encodes the reference once more than the bouquet lists do
        // ("%253a" for "%3a"); undo that so it matches the channel.
        const QVariantMap info = json.value(QStringLiteral("info")).toMap();
        QString ref = info.value(QStringLiteral("ref")).toString();
        ref.replace(QLatin1String("%25"), QLatin1String("%"));
        if (ref.isEmpty() || ref == m_current)
            return;
        // Its bouquet may not be loaded yet: keep the name so Home can show it.
        if (!m_channels.contains(ref)) {
            m_channels.insert(ref, {
                { QStringLiteral("ref"), ref },
                { QStringLiteral("name"), displayName(info.value(QStringLiteral("name")).toString()) },
                { QStringLiteral("number"), 0 },
                { QStringLiteral("picon"), QString() },
                { QStringLiteral("hd"), false },
                { QStringLiteral("encrypted"), false },
            });
        }
        m_current = ref;
        emit currentChanged();
    });
}

void OpenWebifBackend::loadChannels(const QString &bouquetId)
{
    m_loading.insert(bouquetId);
    get(QStringLiteral("/api/getservices"), bouquetId, [this, bouquetId](const QVariantMap &json) {
        // On failure the bouquet stays unloaded, so the next visit tries again.
        m_loading.remove(bouquetId);
        if (json.isEmpty())
            return;
        QVariantList list;
        const QVariantList services = json.value(QStringLiteral("services")).toList();
        for (const QVariant &entry : services) {
            const QVariantMap service = entry.toMap();
            const QString ref = service.value(QStringLiteral("servicereference")).toString();
            if (ref.isEmpty() || isMarker(ref))
                continue;
            const QString name = displayName(service.value(QStringLiteral("servicename")).toString());
            const QVariantMap channel{
                { QStringLiteral("ref"), ref },
                { QStringLiteral("name"), name },
                { QStringLiteral("number"), service.value(QStringLiteral("pos")).toInt() },
                { QStringLiteral("picon"), QString() },   // picons come later: users bring their own
                { QStringLiteral("hd"), name.contains(QLatin1String("HD")) },
                { QStringLiteral("encrypted"), false },   // OpenWebif does not say in this call
            };
            m_channels.insert(ref, channel);
            m_refBouquet.insert(ref, bouquetId);
            list << channel;
        }
        m_bouquetChannels.insert(bouquetId, list);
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

QVariantList OpenWebifBackend::bouquets() const
{
    return m_bouquets;
}

QVariantList OpenWebifBackend::channels(const QString &bouquetId) const
{
    if (!bouquetId.isEmpty() && !m_bouquetChannels.contains(bouquetId) && !m_loading.contains(bouquetId)) {
        // Screens read through const calls; fetching only fills our cache.
        const_cast<OpenWebifBackend *>(this)->loadChannels(bouquetId);
    }
    return m_bouquetChannels.value(bouquetId);
}

QVariantMap OpenWebifBackend::channel(const QString &ref) const
{
    return m_channels.value(ref);
}

QVariantMap OpenWebifBackend::nowNext(const QString &ref) const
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
    if ((neverFetched || ended) && !m_epgLoading.contains(key)) {
        // Screens read through const calls; fetching only fills our cache.
        const_cast<OpenWebifBackend *>(this)->loadEpg(key, inBouquet);
    }
    return m_epg.value(ref, emptyNowNext());
}

void OpenWebifBackend::loadEpg(const QString &key, bool isBouquet)
{
    m_epgLoading.insert(key);
    m_epgFetchedAt.insert(key, QDateTime::currentSecsSinceEpoch());

    if (isBouquet) {
        // Events come in pairs per channel: now first, then next.
        get(QStringLiteral("/api/epgnownext"), key, [this, key](const QVariantMap &json) {
            m_epgLoading.remove(key);
            if (json.isEmpty())
                return;
            QHash<QString, int> seen;
            const QVariantList events = json.value(QStringLiteral("events")).toList();
            for (const QVariant &entry : events) {
                const QVariantMap event = entry.toMap();
                const QString ref = event.value(QStringLiteral("sref")).toString();
                const int index = seen[ref]++;
                if (index > 1)
                    continue;
                QVariantMap nowNext = index == 0 ? emptyNowNext() : m_epg.value(ref, emptyNowNext());
                nowNext[index == 0 ? QStringLiteral("now") : QStringLiteral("next")] = programme(event);
                m_epg.insert(ref, nowNext);
            }
            qCInfo(lcBackend) << "Loaded EPG for" << seen.size() << "channels";
            notifyEpgChanged();
        }, QStringLiteral("bRef"));
        return;
    }

    // One channel: two small calls.
    for (const QString &part : { QStringLiteral("now"), QStringLiteral("next") }) {
        get(QStringLiteral("/api/epgservice") + part, key, [this, key, part](const QVariantMap &json) {
            if (part == QLatin1String("next"))
                m_epgLoading.remove(key);
            if (json.isEmpty())
                return;
            const QVariantList events = json.value(QStringLiteral("events")).toList();
            QVariantMap nowNext = m_epg.value(key, emptyNowNext());
            nowNext[part] = events.isEmpty() ? QVariantMap() : programme(events.first().toMap());
            m_epg.insert(key, nowNext);
            qCInfo(lcBackend) << "Loaded EPG" << part << "for" << m_channels.value(key).value(QStringLiteral("name")).toString()
                              << nowNext.value(part).toMap().value(QStringLiteral("title")).toString();
            notifyEpgChanged();
        });
    }
}

QVariantList OpenWebifBackend::upcoming(const QString &ref) const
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
    if (fetchedAt < 0 || (stale && fetchedAt + kEpgRetrySecs <= now))
        const_cast<OpenWebifBackend *>(this)->loadUpcoming(ref);
    return list.mid(0, 2);
}

void OpenWebifBackend::loadUpcoming(const QString &ref)
{
    m_upcomingFetchedAt.insert(ref, QDateTime::currentSecsSinceEpoch());
    get(QStringLiteral("/api/epgservice"), ref, [this, ref](const QVariantMap &json) {
        if (json.isEmpty())
            return;
        QVariantList list;
        const QVariantList events = json.value(QStringLiteral("events")).toList();
        for (const QVariant &entry : events) {
            const QVariantMap item = programme(entry.toMap());
            if (!item.isEmpty())
                list << item;
            if (list.size() >= 6)   // plenty for the infobar
                break;
        }
        m_upcoming.insert(ref, list);
        notifyEpgChanged();
    });
}

// OpenWebif answers for the whole bouquet in one call; the screen gets one page of it.
QVariantMap OpenWebifBackend::guide(const QString &bouquetId, qint64 from, qint64 to, int page) const
{
    if (bouquetId.isEmpty() || to <= from || page < 0)
        return {};
    const QString key = bouquetId + QLatin1Char('|') + QString::number(from) + QLatin1Char('|') + QString::number(to);
    if (!m_guide.contains(key) && !m_guideLoading.contains(key))
        const_cast<OpenWebifBackend *>(this)->loadGuide(key, bouquetId, from, to);
    const QVariantMap all = m_guide.value(key);
    QVariantMap result;
    for (const QVariant &channel : channels(bouquetId).mid(page * kGuidePage, kGuidePage)) {
        const QString ref = channel.toMap().value(QStringLiteral("ref")).toString();
        if (all.contains(ref))
            result.insert(ref, all.value(ref));
    }
    return result;
}

// epgmulti: "time" is the start in seconds, "endTime" the length in minutes.
void OpenWebifBackend::loadGuide(const QString &key, const QString &bouquetId, qint64 from, qint64 to)
{
    m_guideLoading.insert(key);
    // Joined, not arg(): the encoded reference holds "%3A", which arg() would fill.
    const QString query = QString::fromLatin1(QUrl::toPercentEncoding(bouquetId))
                          + QStringLiteral("&time=") + QString::number(from)
                          + QStringLiteral("&endTime=") + QString::number((to - from + 59) / 60);
    get(QStringLiteral("/api/epgmulti"), query, [this, key, from, to](const QVariantMap &json) {
        m_guideLoading.remove(key);
        if (json.isEmpty())
            return;   // not stored, so the next look tries again
        QVariantMap result;
        const QVariantList events = json.value(QStringLiteral("events")).toList();
        for (const QVariant &entry : events) {
            const QVariantMap event = entry.toMap();
            const QVariantMap item = programme(event);
            if (item.isEmpty() || item.value(QStringLiteral("end")).toLongLong() <= from
                || item.value(QStringLiteral("start")).toLongLong() >= to)
                continue;
            const QString ref = event.value(QStringLiteral("sref")).toString();
            QVariantList list = result.value(ref).toList();
            list << item;
            result.insert(ref, list);
        }
        // Keep the cache small: only a few windows per bouquet are ever looked at.
        if (m_guide.size() > 40)
            m_guide.clear();
        m_guide.insert(key, result);
        qCInfo(lcBackend) << "Loaded guide:" << events.size() << "programmes for" << result.size() << "channels";
        notifyEpgChanged();
    }, QStringLiteral("bRef"), true);
}

// ECM needs the bridge (BridgeBackend). Picture size and reception come from OpenWebif for the
// channel playing now, so the infobar can be judged on the PC.
QVariantMap OpenWebifBackend::serviceInfo(const QString &ref) const
{
    QVariantMap info{ { QStringLiteral("source"), sourceText(ref) }, { QStringLiteral("snr"), QString() }, { QStringLiteral("ecm"), QString() } };
    if (ref == m_current && !m_liveInfo.isEmpty() && m_liveInfo.value(QStringLiteral("ref")).toString() == ref) {
        for (auto it = m_liveInfo.cbegin(); it != m_liveInfo.cend(); ++it)
            if (it.key() != QLatin1String("ref"))
                info.insert(it.key(), it.value());
    }
    return info;
}

void OpenWebifBackend::loadLive()
{
    if (!m_connected || m_current.isEmpty())
        return;
    const QString ref = m_current;
    get(QStringLiteral("/api/getcurrent"), QString(), [this, ref](const QVariantMap &json) {
        const QVariantMap cur = json.value(QStringLiteral("info")).toMap();
        if (cur.isEmpty() || ref != m_current)
            return;
        QVariantMap video;
        const int w = cur.value(QStringLiteral("width")).toInt();
        const int h = cur.value(QStringLiteral("height")).toInt();
        if (w > 0 && h > 0)
            video = { { QStringLiteral("width"), w }, { QStringLiteral("height"), h },
                      { QStringLiteral("wide"), cur.value(QStringLiteral("iswidescreen")).toBool() } };
        get(QStringLiteral("/api/signal"), QString(), [this, ref, video](const QVariantMap &sig) {
            if (ref != m_current)
                return;
            QVariantMap next{ { QStringLiteral("ref"), ref }, { QStringLiteral("video"), video } };
            if (sig.contains(QStringLiteral("snr"))) {
                next.insert(QStringLiteral("snrPercent"), sig.value(QStringLiteral("snr")).toInt());
                next.insert(QStringLiteral("snrDb"), sig.value(QStringLiteral("snr_db")).toString().toDouble());
                next.insert(QStringLiteral("strength"), sig.value(QStringLiteral("agc")).toInt());
                next.insert(QStringLiteral("ber"), sig.value(QStringLiteral("ber")).toInt());
            }
            if (next != m_liveInfo) {
                m_liveInfo = next;
                notifyEpgChanged();
            }
            // Tuner for the infobar's tuner line (OpenWebif gives the number and type; the frequency needs the bridge)
            if (sig.contains(QStringLiteral("tunernumber"))) {
                QVariantMap tuner{ { QStringLiteral("source"), QStringLiteral("tuner") },
                                   { QStringLiteral("slot"), QString(QChar('A' + qBound(0, sig.value(QStringLiteral("tunernumber")).toInt(), 25))) },
                                   { QStringLiteral("tunerType"), sig.value(QStringLiteral("tunertype")).toString() } };
                if (tuner != m_tunerSignal) {
                    m_tunerSignal = tuner;
                    emit tunerSignalChanged();
                }
            }
        });
    });
}

void OpenWebifBackend::checkEpgEnded()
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

bool OpenWebifBackend::zap(const QString &ref)
{
    if (ref.isEmpty()) {
        qCWarning(lcBackend) << "Zap refused, no channel given";
        return false;
    }
    // At start the box plays the channel itself; OK on it moves it to the PC.
    if (ref == m_current && (m_config.onBox || !m_liveUrl.isEmpty()))
        return true;
    const QString name = m_channels.value(ref).value(QStringLiteral("name")).toString();

    // Internet stream: the PC opens the address itself. The box goes to
    // standby first (Enigma2 then stops its own stream), so only one
    // connection is ever open. PC development only.
    const QString internetUrl = m_config.onBox ? QString() : internetStreamUrl(ref);
    if (!internetUrl.isEmpty()) {
        setBoxStandby(true);
        m_current = ref;
        m_liveUrl = internetUrl;
        qCInfo(lcBackend) << "Playing internet stream on the PC:" << name;
        emit currentChanged();
        return true;
    }

    // Tuner channel: the box tunes, and the PC watches it through port 8001.
    if (!m_config.onBox)
        setBoxStandby(false);
    get(QStringLiteral("/api/zap"), ref, [this, ref, name](const QVariantMap &json) {
        if (!json.value(QStringLiteral("result")).toBool()) {
            qCWarning(lcBackend) << "Box refused zap to" << name;   // never the reference: IPTV ones hold logins
            return;
        }
        m_current = ref;
        if (!m_config.onBox)
            m_liveUrl = QStringLiteral("http://%1:%2/%3").arg(m_config.host).arg(m_config.streamPort)
                            .arg(QString::fromLatin1(QUrl::toPercentEncoding(ref, ":")));
        qCInfo(lcBackend) << "Zapped to" << name;
        emit currentChanged();
    });
    return true;
}


// OpenWebif power states: 4 = wake up, 5 = standby.
void OpenWebifBackend::setBoxStandby(bool standby)
{
    if (m_boxStandby == standby)
        return;
    m_boxStandby = standby;
    qCInfo(lcBackend) << (standby ? "Box to standby (its stream stops)" : "Waking the box");
    get(QStringLiteral("/api/powerstate"), standby ? QStringLiteral("5") : QStringLiteral("4"),
        [](const QVariantMap &) {}, QStringLiteral("newstate"));
}

// The PC put the box in standby to play a stream itself: wake it on the
// channel the viewer was watching, so the TV carries on where the PC stopped.
void OpenWebifBackend::shutdown()
{
    if (!m_boxStandby)
        return;
    qCInfo(lcBackend) << "App closing: waking the box";
    if (getNow(QStringLiteral("/api/powerstate"), QStringLiteral("4"), QStringLiteral("newstate")) && !m_current.isEmpty())
        getNow(QStringLiteral("/api/zap"), m_current, QStringLiteral("sRef"));
    m_boxStandby = false;
}

// Waits for the answer (at most a few seconds). Only for shutdown, when
// nothing else needs to happen meanwhile.
bool OpenWebifBackend::getNow(const QString &path, const QString &value, const QString &key)
{
    bool ok = false;
    QEventLoop loop;
    get(path, value, [&ok, &loop](const QVariantMap &json) {
        ok = json.value(QStringLiteral("result")).toBool();
        loop.quit();
    }, key);
    QTimer::singleShot(4000, &loop, &QEventLoop::quit);
    loop.exec();
    if (!ok)
        qCWarning(lcBackend) << "Box did not confirm" << path;
    return ok;
}

bool OpenWebifBackend::handover(const QString &screen)
{
    qCWarning(lcBackend) << "Handover to" << screen << "is not possible over OpenWebif (needs the bridge, stage 6)";
    return false;
}

void OpenWebifBackend::endHandover()
{
}
