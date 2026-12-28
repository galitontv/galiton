// IPTV part of the backend layer: one cache for every backend (bridge on the box, fake data on the PC).
// A backend only sends requests (Backend::iptvCall); everything here is shared. Screens read through
// the Q_INVOKABLE functions inside bindings: a missing piece is asked for once, and iptvChanged /
// iptvEpgChanged tell the bindings to read again when it arrives. Logs hold counts and the box's
// short reasons only; the box never sends a password, an M3U link or a stream link, and the password
// of a new account is passed through once (iptvAddAccount) and never logged or kept.
#include "backend/Backend.h"

#include "backend/PiconImages.h"
#include "logging/Log.h"

#include <QDateTime>
#include <QTimer>
#include <QUrl>

#include <utility>

namespace {

constexpr qint64 kIptvEpgRetrySecs = 120;   // never ask for the same channel's guide more often
constexpr int kIptvEpgBatch = 200;          // the bridge answers at most this many keys per request
constexpr int kIptvBusyRetryMs = 1500;      // the box was saving a list ("busy"): ask again after this
constexpr int kIptvPiconBatch = 100;        // the bridge answers at most this many (50 with the pictures)
const QChar kSep(0x1f);

QString pageKey(int account, const QString &filter, const QString &group, int offset)
{
    return QString::number(account) + kSep + filter + kSep + group + kSep + QString::number(offset);
}

QString epgKey(int account, const QString &key)
{
    return QString::number(account) + kSep + key;
}

// Only the box's known phases reach the screens: "starting", "reconnecting", or "" (really playing)
QString cleanPhase(const QString &phase)
{
    return phase == QLatin1String("starting") || phase == QLatin1String("reconnecting") ? phase : QString();
}

bool failedReply(const QVariantMap &reply)
{
    return reply.isEmpty() || reply.value(QStringLiteral("type")).toString() == QLatin1String("error");
}

QString errorOf(const QVariantMap &reply)
{
    return reply.isEmpty() ? QStringLiteral("no answer") : reply.value(QStringLiteral("error")).toString();
}

// Not a real answer: the box is saving a list, or Enigma2 was held up (a slow stream opening) and did not answer
// in time. Asked again a moment later, never kept as an empty list (Zero 4K, 16 Dec: "This group has no channels").
bool retryLater(const QString &error)
{
    return error == QLatin1String("busy") || error == QLatin1String("no answer");
}

// Bridge programme { start, stop, title, desc } -> the screens' programme { title, start, end, description }
QVariantMap iptvProgramme(const QVariant &value)
{
    const QVariantMap p = value.toMap();
    const qint64 start = p.value(QStringLiteral("start")).toLongLong();
    if (start <= 0)
        return {};
    return {
        { QStringLiteral("title"), p.value(QStringLiteral("title")).toString() },
        { QStringLiteral("start"), start },
        { QStringLiteral("end"), p.value(QStringLiteral("stop")).toLongLong() },
        { QStringLiteral("description"), p.value(QStringLiteral("desc")).toString().trimmed() },
    };
}

QVariantMap emptyIptvNowNext()
{
    return { { QStringLiteral("now"), QVariantMap() }, { QStringLiteral("next"), QVariantMap() } };
}

}

void Backend::loadIptvAccounts()
{
    if (m_iptvAccountsLoading)
        return;
    const int generation = m_iptvGeneration;
    m_iptvAccountsLoading = true;
    const bool sent = iptvCall(QStringLiteral("iptvAccounts"), {}, [this, generation](const QVariantMap &reply) {
        if (generation != m_iptvGeneration)
            return;
        m_iptvAccountsLoading = false;
        if (failedReply(reply)) {
            qCWarning(lcBackend) << "IPTV accounts not read:" << errorOf(reply);
            return;
        }
        m_iptvAccounts = reply.value(QStringLiteral("accounts")).toList();
        m_iptvAccountsLoaded = true;
        // What plays may have been read from the box before the accounts came (after a UI restart):
        // the infobar gets the account's name now
        if (!m_iptvPlaying.isEmpty()) {
            const QString name = iptvAccount(m_iptvPlaying.value(QStringLiteral("account")).toInt())
                                     .value(QStringLiteral("name")).toString();
            if (name != m_iptvPlaying.value(QStringLiteral("accountName")).toString()) {
                m_iptvPlaying.insert(QStringLiteral("accountName"), name);
                emit iptvPlayingChanged();
            }
        }
        const QVariantMap refresh = reply.value(QStringLiteral("refresh")).toMap();
        if (refresh != m_iptvRefresh) {
            m_iptvRefresh = refresh;
            emit iptvRefreshChanged();
        }
        qCInfo(lcBackend) << "IPTV accounts:" << m_iptvAccounts.size();
        ++m_iptvRevision;
        emit iptvChanged();
    });
    if (!sent)
        m_iptvAccountsLoading = false;
}

QVariantMap Backend::iptvAccount(int account) const
{
    for (const QVariant &value : m_iptvAccounts) {
        const QVariantMap map = value.toMap();
        if (map.value(QStringLiteral("id")).toInt() == account)
            return map;
    }
    return {};
}

QVariantList Backend::iptvGroups(int account) const
{
    const auto found = m_iptvGroups.constFind(account);
    if (found != m_iptvGroups.constEnd())
        return found.value();
    if (account <= 0 || m_iptvGroupsLoading.contains(account))
        return m_iptvStaleGroups.value(account);
    auto *self = const_cast<Backend *>(this);
    const int generation = m_iptvGeneration;
    m_iptvGroupsLoading.insert(account);
    const bool sent = self->iptvCall(QStringLiteral("iptvGroups"), { { QStringLiteral("account"), account } },
                                     [self, account, generation](const QVariantMap &reply) {
        if (generation != self->m_iptvGeneration)
            return;
        self->m_iptvGroupsLoading.remove(account);
        if (failedReply(reply)) {
            const QString error = errorOf(reply);
            qCWarning(lcBackend) << "IPTV groups of account" << account << "not read:" << error;
            if (retryLater(error)) {
                QTimer::singleShot(kIptvBusyRetryMs, self, [self] { ++self->m_iptvRevision; emit self->iptvChanged(); });
                return;
            }
        }
        self->m_iptvGroups.insert(account, reply.value(QStringLiteral("groups")).toList());
        self->m_iptvStaleGroups.remove(account);
        ++self->m_iptvRevision;
        emit self->iptvChanged();
    });
    if (!sent)
        m_iptvGroupsLoading.remove(account);
    return m_iptvStaleGroups.value(account);
}

bool Backend::iptvGroupsLoaded(int account) const
{
    return m_iptvGroups.contains(account) || m_iptvStaleGroups.contains(account);
}

QVariantList Backend::iptvChannelPage(int account, const QString &filter, const QString &group, int offset) const
{
    const QString key = pageKey(account, filter, group, offset);
    const auto found = m_iptvPages.constFind(key);
    if (found != m_iptvPages.constEnd())
        return found.value();
    if (account <= 0 || offset < 0 || m_iptvPagesLoading.contains(key))
        return m_iptvStalePages.value(key);
    QVariantMap params { { QStringLiteral("account"), account }, { QStringLiteral("offset"), offset },
                         { QStringLiteral("limit"), kIptvPage } };
    if (filter == QLatin1String("group"))
        params.insert(QStringLiteral("group"), group);
    else if (filter == QLatin1String("favorites") || filter == QLatin1String("hidden") || filter == QLatin1String("noguide"))
        params.insert(QStringLiteral("only"), filter);
    auto *self = const_cast<Backend *>(this);
    const int generation = m_iptvGeneration;
    m_iptvPagesLoading.insert(key);
    const bool sent = self->iptvCall(QStringLiteral("iptvChannels"), params, [self, key, account, generation](const QVariantMap &reply) {
        if (generation != self->m_iptvGeneration)
            return;
        self->m_iptvPagesLoading.remove(key);
        if (failedReply(reply)) {
            const QString error = errorOf(reply);
            qCWarning(lcBackend) << "IPTV channels of account" << account << "not read:" << error;
            if (retryLater(error)) {
                QTimer::singleShot(kIptvBusyRetryMs, self, [self] { ++self->m_iptvRevision; emit self->iptvChanged(); });
                return;
            }
        }
        self->m_iptvPages.insert(key, reply.value(QStringLiteral("channels")).toList());
        self->m_iptvStalePages.remove(key);
        ++self->m_iptvRevision;
        emit self->iptvChanged();
    });
    if (!sent)
        m_iptvPagesLoading.remove(key);
    return m_iptvStalePages.value(key);
}

bool Backend::iptvPageLoaded(int account, const QString &filter, const QString &group, int offset) const
{
    const QString key = pageKey(account, filter, group, offset);
    return m_iptvPages.contains(key) || m_iptvStalePages.contains(key);
}

QVariantMap Backend::iptvNowNext(int account, const QString &key) const
{
    if (account <= 0 || key.isEmpty())
        return emptyIptvNowNext();
    const QString id = epgKey(account, key);
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    const auto found = m_iptvEpg.constFind(id);
    const bool stale = found != m_iptvEpg.constEnd()
                       && found.value().value(QStringLiteral("now")).toMap().value(QStringLiteral("end")).toLongLong() > 0
                       && found.value().value(QStringLiteral("now")).toMap().value(QStringLiteral("end")).toLongLong() <= now;
    if ((found == m_iptvEpg.constEnd() || stale) && now - m_iptvEpgAskedAt.value(id, 0) > kIptvEpgRetrySecs) {
        m_iptvEpgAskedAt.insert(id, now);
        m_iptvEpgQueue[account].append(key);
        if (!m_iptvEpgFlushQueued) {
            m_iptvEpgFlushQueued = true;
            QTimer::singleShot(0, const_cast<Backend *>(this), [this] { iptvFlushEpg(); });
        }
    }
    return found != m_iptvEpg.constEnd() ? found.value() : emptyIptvNowNext();
}

// One request per account and batch for the rows drawn in the same moment
void Backend::iptvFlushEpg() const
{
    m_iptvEpgFlushQueued = false;
    const auto queue = m_iptvEpgQueue;
    m_iptvEpgQueue.clear();
    auto *self = const_cast<Backend *>(this);
    for (auto it = queue.constBegin(); it != queue.constEnd(); ++it) {
        const int account = it.key();
        for (int from = 0; from < it.value().size(); from += kIptvEpgBatch) {
            const QStringList keys = it.value().mid(from, kIptvEpgBatch);
            // Not dropped when lists change (favourites...): the guide stays right; reset() clears it
            self->iptvCall(QStringLiteral("iptvNowNext"),
                           { { QStringLiteral("account"), account }, { QStringLiteral("keys"), keys } },
                           [self, account, keys](const QVariantMap &reply) {
                if (failedReply(reply)) {
                    qCWarning(lcBackend) << "IPTV guide of account" << account << "not read:" << errorOf(reply);
                    for (const QString &key : keys)   // ask again a little later
                        self->m_iptvEpgAskedAt.insert(epgKey(account, key), 0);
                    return;
                }
                const QVariantMap epg = reply.value(QStringLiteral("epg")).toMap();
                for (const QString &key : keys) {
                    const QVariantMap entry = epg.value(key).toMap();
                    self->m_iptvEpg.insert(epgKey(account, key),
                                           { { QStringLiteral("now"), iptvProgramme(entry.value(QStringLiteral("now"))) },
                                             { QStringLiteral("next"), iptvProgramme(entry.value(QStringLiteral("next"))) } });
                }
                ++self->m_iptvEpgRevision;
                emit self->iptvEpgChanged();
            });
        }
    }
}

QVariantList Backend::iptvSearch(const QString &query) const
{
    const QString q = query.simplified();
    if (q.isEmpty())
        return {};
    const auto found = m_iptvSearch.constFind(q);
    if (found == m_iptvSearch.constEnd()) {
        if (!m_iptvSearchLoading.contains(q)) {
            auto *self = const_cast<Backend *>(this);
            const int generation = m_iptvGeneration;
            m_iptvSearchLoading.insert(q);
            const bool sent = self->iptvCall(QStringLiteral("iptvSearch"),
                                             { { QStringLiteral("query"), q }, { QStringLiteral("limit"), kIptvSearchLimit } },
                                             [self, q, generation](const QVariantMap &reply) {
                if (generation != self->m_iptvGeneration)
                    return;
                self->m_iptvSearchLoading.remove(q);
                if (failedReply(reply)) {
                    // Never log the query: viewers may type anything. The reason is the box's short text.
                    qCWarning(lcBackend) << "IPTV search not answered:" << errorOf(reply);
                    if (retryLater(errorOf(reply))) {
                        QTimer::singleShot(kIptvBusyRetryMs, self, [self] { ++self->m_iptvRevision; emit self->iptvChanged(); });
                        return;
                    }
                }
                self->m_iptvSearch.insert(q, { { QStringLiteral("results"), reply.value(QStringLiteral("results")).toList() },
                                               { QStringLiteral("more"), reply.value(QStringLiteral("more")).toBool() } });
                ++self->m_iptvRevision;
                emit self->iptvChanged();
            });
            if (!sent)
                m_iptvSearchLoading.remove(q);
        }
        return {};
    }
    QHash<int, QString> names;
    for (const QVariant &value : m_iptvAccounts) {
        const QVariantMap a = value.toMap();
        names.insert(a.value(QStringLiteral("id")).toInt(), a.value(QStringLiteral("name")).toString());
    }
    QVariantList results;
    for (const QVariant &value : found.value().value(QStringLiteral("results")).toList()) {
        QVariantMap row = value.toMap();
        const int account = row.value(QStringLiteral("account")).toInt();
        const QString key = row.value(QStringLiteral("key")).toString();
        row.insert(QStringLiteral("ref"), QStringLiteral("iptv:%1:%2").arg(account).arg(key));
        row.insert(QStringLiteral("accountName"), names.value(account));
        const QString own = iptvPicon(account, key);
        row.insert(QStringLiteral("picon"), own.isEmpty() ? row.value(QStringLiteral("logo")).toString() : own);
        row.insert(QStringLiteral("iptv"), true);
        results.append(row);
    }
    return results;
}

QVariantMap Backend::iptvGuide(int account, const QString &filter, const QString &group, int page,
                               qint64 from, qint64 to) const
{
    if (account <= 0 || page < 0 || to <= from)
        return {};
    // The page's channels first (asked for by iptvChannelPage when missing; iptvChanged follows)
    if (!iptvPageLoaded(account, filter, group, page * kIptvPage)) {
        iptvChannelPage(account, filter, group, page * kIptvPage);
        return {};
    }
    QStringList keys;
    for (const QVariant &value : iptvChannelPage(account, filter, group, page * kIptvPage))
        keys << value.toMap().value(QStringLiteral("key")).toString();
    if (keys.isEmpty())
        return {};
    // Keyed by the channels themselves: a favourite or hidden channel shifts pages, the guide stays right
    const QString id = QString::number(account) + kSep + QString::number(from) + kSep + QString::number(to) + kSep
                       + QString::number(qHash(keys.join(kSep)), 16);
    const auto found = m_iptvGuide.constFind(id);
    if (found != m_iptvGuide.constEnd())
        return found.value();
    if (m_iptvGuideLoading.contains(id))
        return {};
    auto *self = const_cast<Backend *>(this);
    m_iptvGuideLoading.insert(id);
    // Answers are kept even after the lists changed: they are keyed by the channels they are for
    const bool sent = self->iptvCall(QStringLiteral("iptvGuide"),
                                     { { QStringLiteral("account"), account }, { QStringLiteral("keys"), keys },
                                       { QStringLiteral("from"), from }, { QStringLiteral("to"), to } },
                                     [self, id, account](const QVariantMap &reply) {
        self->m_iptvGuideLoading.remove(id);
        if (failedReply(reply)) {
            qCWarning(lcBackend) << "IPTV guide grid of account" << account << "not read:" << errorOf(reply);
            if (retryLater(errorOf(reply)))
                QTimer::singleShot(kIptvBusyRetryMs, self, [self] { ++self->m_iptvEpgRevision; emit self->iptvEpgChanged(); });
            return;
        }
        QVariantMap grid;
        const QVariantMap guide = reply.value(QStringLiteral("guide")).toMap();
        for (auto it = guide.cbegin(); it != guide.cend(); ++it) {
            QVariantList programmes;
            for (const QVariant &p : it.value().toList()) {
                const QVariantMap programme = iptvProgramme(p);
                if (!programme.isEmpty())
                    programmes << programme;
            }
            grid.insert(QStringLiteral("iptv:%1:%2").arg(account).arg(it.key()), programmes);
        }
        self->m_iptvGuide.insert(id, grid);
        ++self->m_iptvEpgRevision;
        emit self->iptvEpgChanged();
    });
    if (!sent)
        m_iptvGuideLoading.remove(id);
    return {};
}

QString Backend::iptvPicon(int account, const QString &key) const
{
    if (account <= 0 || key.isEmpty())
        return QString();
    const QString id = epgKey(account, key);
    const auto found = m_iptvPicons.constFind(id);
    if (found != m_iptvPicons.constEnd())
        return found.value();
    m_iptvPicons.insert(id, QString());   // asked once; "" until the answer
    m_iptvPiconQueue[account].append(key);
    if (!m_iptvPiconFlushQueued) {
        m_iptvPiconFlushQueued = true;
        QTimer::singleShot(0, const_cast<Backend *>(this), [this] { iptvFlushPicons(); });
    }
    return QString();
}

// On the box the UI reads the picon file; on the PC the box sends the picture (smaller batches)
void Backend::iptvFlushPicons() const
{
    m_iptvPiconFlushQueued = false;
    const auto queue = m_iptvPiconQueue;
    m_iptvPiconQueue.clear();
    auto *self = const_cast<Backend *>(this);
    const bool data = !onBox();
    const int batch = data ? kIptvPiconBatch / 2 : kIptvPiconBatch;
    for (auto it = queue.constBegin(); it != queue.constEnd(); ++it) {
        const int account = it.key();
        for (int from = 0; from < it.value().size(); from += batch) {
            QVariantMap params { { QStringLiteral("account"), account }, { QStringLiteral("keys"), it.value().mid(from, batch) } };
            if (data)
                params.insert(QStringLiteral("data"), true);
            self->iptvCall(QStringLiteral("iptvPicons"), params, [self, account](const QVariantMap &reply) {
                if (failedReply(reply))
                    return;   // the provider's logo or the name tile stays
                const QVariantMap found = reply.value(QStringLiteral("picons")).toMap();
                if (found.isEmpty())
                    return;
                for (auto p = found.cbegin(); p != found.cend(); ++p) {
                    const QString value = p.value().toString();
                    QString url;
                    if (value.startsWith(QLatin1String("data:")))
                        url = PiconImages::instance()->add(QStringLiteral("iptv:%1:%2").arg(account).arg(p.key()),
                                                           QByteArray::fromBase64(value.section(QLatin1Char(','), 1).toLatin1()));
                    else if (value.startsWith(QLatin1Char('/')))
                        url = QUrl::fromLocalFile(value).toString();
                    else if (value.startsWith(QLatin1String("qrc:")))   // fake data
                        url = value;
                    if (!url.isEmpty())
                        self->m_iptvPicons.insert(epgKey(account, p.key()), url);
                }
                qCInfo(lcBackend) << "IPTV picons found:" << found.size();
                ++self->m_iptvRevision;
                emit self->iptvChanged();
            });
        }
    }
}

bool Backend::iptvSetAccountGuide(int account, const QVariantMap &changes)
{
    // Only what the box knows. Never logged: the link may hold a token.
    QVariantMap params { { QStringLiteral("account"), account } };
    if (changes.contains(QStringLiteral("epg")))
        params.insert(QStringLiteral("epg"), changes.value(QStringLiteral("epg")).toString().trimmed());
    if (changes.contains(QStringLiteral("guideDays")))
        params.insert(QStringLiteral("guideDays"), changes.value(QStringLiteral("guideDays")).toInt());
    if (changes.contains(QStringLiteral("insecure")))
        params.insert(QStringLiteral("insecure"), changes.value(QStringLiteral("insecure")).toBool());
    if (changes.contains(QStringLiteral("connections")))
        params.insert(QStringLiteral("connections"), changes.value(QStringLiteral("connections")).toInt());
    return iptvCall(QStringLiteral("iptvAccountSet"), params, [this, account](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        if (ok)
            qCInfo(lcBackend) << "IPTV account" << account << "guide settings changed";
        else
            qCWarning(lcBackend) << "IPTV account" << account << "guide settings not changed:" << errorOf(reply);
        if (ok) {
            m_iptvAccountsLoading = false;
            loadIptvAccounts();
        }
        emit iptvDone(QStringLiteral("accountSet"), ok, ok ? QString() : errorOf(reply), account);
    });
}

QVariantList Backend::iptvGuideChannelPage(int account, const QString &query, int offset) const
{
    if (account <= 0 || offset < 0)
        return {};
    const QString q = query.simplified();
    const QString id = QString::number(account) + kSep + q + kSep + QString::number(offset);
    const auto found = m_iptvGuideChannels.constFind(id);
    if (found != m_iptvGuideChannels.constEnd())
        return found.value().value(QStringLiteral("channels")).toList();
    if (m_iptvGuideChannelsLoading.contains(id))
        return {};
    auto *self = const_cast<Backend *>(this);
    m_iptvGuideChannelsLoading.insert(id);
    QVariantMap params { { QStringLiteral("account"), account }, { QStringLiteral("offset"), offset },
                         { QStringLiteral("limit"), kIptvPage } };
    if (!q.isEmpty())
        params.insert(QStringLiteral("query"), q);
    const bool sent = self->iptvCall(QStringLiteral("iptvGuideChannels"), params, [self, id, account](const QVariantMap &reply) {
        self->m_iptvGuideChannelsLoading.remove(id);
        if (failedReply(reply)) {
            qCWarning(lcBackend) << "IPTV guide channels of account" << account << "not read:" << errorOf(reply);
            if (retryLater(errorOf(reply))) {
                QTimer::singleShot(kIptvBusyRetryMs, self, [self] { ++self->m_iptvRevision; emit self->iptvChanged(); });
                return;
            }
        }
        self->m_iptvGuideChannels.insert(id, { { QStringLiteral("channels"), reply.value(QStringLiteral("channels")).toList() },
                                               { QStringLiteral("total"), reply.value(QStringLiteral("total"), 0).toInt() } });
        ++self->m_iptvRevision;
        emit self->iptvChanged();
    });
    if (!sent)
        m_iptvGuideChannelsLoading.remove(id);
    return {};
}

int Backend::iptvGuideChannelTotal(int account, const QString &query) const
{
    const QString id = QString::number(account) + kSep + query.simplified() + kSep + QString::number(0);
    const auto found = m_iptvGuideChannels.constFind(id);
    return found == m_iptvGuideChannels.constEnd() ? -1 : found.value().value(QStringLiteral("total")).toInt();
}

bool Backend::iptvSetGuideMatch(int account, const QString &key, const QString &guideId)
{
    return iptvCall(QStringLiteral("iptvSetGuideMatch"),
                    { { QStringLiteral("account"), account }, { QStringLiteral("key"), key },
                      { QStringLiteral("guideId"), guideId } },
                    [this, account, guideId](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        if (ok)
            qCInfo(lcBackend) << "IPTV guide match" << (guideId.isEmpty() ? "removed" : "set") << "for account" << account;
        else
            qCWarning(lcBackend) << "IPTV guide match not changed:" << errorOf(reply);
        // now: a match to (or from) Enigma2's own guide works at once (bridge 0.34), so the guide read
        // before is forgotten; a match to the provider's guide waits for the next refresh
        const bool now = ok && reply.value(QStringLiteral("now")).toBool();
        if (now) {
            m_iptvEpg.clear();
            m_iptvEpgAskedAt.clear();
            m_iptvGuide.clear();
            ++m_iptvEpgRevision;
            emit iptvEpgChanged();
        }
        if (ok)
            iptvChannelsChanged();
        emit iptvDone(now ? QStringLiteral("matchNow") : QStringLiteral("match"), ok, ok ? QString() : errorOf(reply), account);
    });
}

QVariantList Backend::iptvFavorites() const
{
    if (!m_iptvFavoritesLoaded && !m_iptvFavoritesLoading) {
        auto *self = const_cast<Backend *>(this);
        const int generation = m_iptvGeneration;
        m_iptvFavoritesLoading = true;
        const bool sent = self->iptvCall(QStringLiteral("iptvFavorites"), {}, [self, generation](const QVariantMap &reply) {
            if (generation != self->m_iptvGeneration)
                return;
            self->m_iptvFavoritesLoading = false;
            if (failedReply(reply)) {
                qCWarning(lcBackend) << "IPTV favourites not read:" << errorOf(reply);
                if (retryLater(errorOf(reply))) {
                    QTimer::singleShot(kIptvBusyRetryMs, self, [self] { ++self->m_iptvRevision; emit self->iptvChanged(); });
                    return;
                }
            }
            self->m_iptvFavorites = reply.value(QStringLiteral("favorites")).toList();
            self->m_iptvFavoritesLoaded = true;
            ++self->m_iptvRevision;
            emit self->iptvChanged();
        });
        if (!sent)
            m_iptvFavoritesLoading = false;
    }
    QHash<int, QString> names;
    for (const QVariant &value : m_iptvAccounts) {
        const QVariantMap a = value.toMap();
        names.insert(a.value(QStringLiteral("id")).toInt(), a.value(QStringLiteral("name")).toString());
    }
    QVariantList rows;
    for (const QVariant &value : m_iptvFavorites) {
        QVariantMap row = value.toMap();
        const int account = row.value(QStringLiteral("account")).toInt();
        row.insert(QStringLiteral("ref"), QStringLiteral("iptv:%1:%2").arg(account).arg(row.value(QStringLiteral("key")).toString()));
        row.insert(QStringLiteral("accountName"), names.value(account));
        const QString own = iptvPicon(account, row.value(QStringLiteral("key")).toString());
        row.insert(QStringLiteral("picon"), own.isEmpty() ? row.value(QStringLiteral("logo")).toString() : own);
        row.insert(QStringLiteral("favorite"), true);
        row.insert(QStringLiteral("iptv"), true);
        rows.append(row);
    }
    return rows;
}

QVariantList Backend::iptvRecent(const QStringList &keys) const
{
    QStringList asked;
    for (const QString &key : keys) {
        if (!asked.contains(key))
            asked.append(key);
        if (asked.size() == 12)
            break;
    }
    if (asked.isEmpty())
        return {};
    const QString id = asked.join(QLatin1Char(','));
    const auto found = m_iptvRecent.constFind(id);
    if (found == m_iptvRecent.constEnd()) {
        if (!m_iptvRecentLoading.contains(id)) {
            auto *self = const_cast<Backend *>(this);
            const int generation = m_iptvGeneration;
            m_iptvRecentLoading.insert(id);
            const bool sent = self->iptvCall(QStringLiteral("iptvRecent"), { { QStringLiteral("keys"), asked } },
                                             [self, id, generation](const QVariantMap &reply) {
                if (generation != self->m_iptvGeneration)
                    return;
                self->m_iptvRecentLoading.remove(id);
                if (failedReply(reply)) {
                    // A bridge older than 0.36 does not know the command: no IPTV in the row
                    qCWarning(lcBackend) << "IPTV recently watched not read:" << errorOf(reply);
                    if (retryLater(errorOf(reply))) {
                        QTimer::singleShot(kIptvBusyRetryMs, self, [self] { ++self->m_iptvRevision; emit self->iptvChanged(); });
                        return;
                    }
                }
                self->m_iptvRecent.insert(id, reply.value(QStringLiteral("channels")).toList());
                ++self->m_iptvRevision;
                emit self->iptvChanged();
            });
            if (!sent)
                m_iptvRecentLoading.remove(id);
        }
        return {};
    }
    QHash<int, QString> names;
    for (const QVariant &value : m_iptvAccounts) {
        const QVariantMap a = value.toMap();
        names.insert(a.value(QStringLiteral("id")).toInt(), a.value(QStringLiteral("name")).toString());
    }
    QVariantList rows;
    for (const QVariant &value : *found) {
        QVariantMap row = value.toMap();
        const int account = row.value(QStringLiteral("account")).toInt();
        const QString key = row.value(QStringLiteral("key")).toString();
        row.insert(QStringLiteral("ref"), QStringLiteral("iptv:%1:%2").arg(account).arg(key));
        row.insert(QStringLiteral("accountName"), names.value(account));
        const QString own = iptvPicon(account, key);
        row.insert(QStringLiteral("picon"), own.isEmpty() ? row.value(QStringLiteral("logo")).toString() : own);
        row.insert(QStringLiteral("iptv"), true);
        rows.append(row);
    }
    return rows;
}

bool Backend::iptvSearchLoaded(const QString &query) const
{
    const QString q = query.simplified();
    return q.isEmpty() || m_iptvSearch.contains(q);
}

bool Backend::iptvSearchMore(const QString &query) const
{
    return m_iptvSearch.value(query.simplified()).value(QStringLiteral("more")).toBool();
}

bool Backend::iptvAddAccount(const QVariantMap &fields)
{
    // Only the fields the box knows; empty ones are left out. Never logged: the password is in here.
    static const QStringList kFields = { QStringLiteral("name"), QStringLiteral("kind"), QStringLiteral("server"),
                                         QStringLiteral("username"), QStringLiteral("password"),
                                         QStringLiteral("source"), QStringLiteral("epg") };
    QVariantMap params;
    for (const QString &name : kFields) {
        const QString value = fields.value(name).toString().trimmed();
        if (!value.isEmpty())
            params.insert(name, name == QLatin1String("password") ? fields.value(name).toString() : value);
    }
    if (fields.value(QStringLiteral("insecure")).toBool())
        params.insert(QStringLiteral("insecure"), true);   // accept the provider's certificate as it is
    const QString kind = params.value(QStringLiteral("kind")).toString();
    const bool sent = iptvCall(QStringLiteral("iptvAccountAdd"), params, [this, kind](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        const int account = reply.value(QStringLiteral("account")).toInt();
        if (ok)
            qCInfo(lcBackend).noquote() << "IPTV account" << account << "added:" << kind;
        else
            qCWarning(lcBackend) << "IPTV account not added:" << errorOf(reply);
        if (ok)
            iptvChannelsChanged();
        emit iptvDone(QStringLiteral("add"), ok, ok ? QString() : errorOf(reply), account);
        // A new account's channels load by themselves, wherever it was added (wizard or IPTV app)
        if (ok && account > 0) {
            m_iptvWaiting.append(account);
            emit iptvRefreshChanged();
            iptvLoadNext();
        }
    });
    if (!sent)
        qCWarning(lcBackend) << "IPTV account not added: no connection to the box";
    return sent;
}

bool Backend::iptvRemoveAccount(int account)
{
    const bool sent = iptvCall(QStringLiteral("iptvAccountRemove"), { { QStringLiteral("account"), account } },
                               [this, account](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        if (ok)
            qCInfo(lcBackend) << "IPTV account" << account << "removed";
        else
            qCWarning(lcBackend) << "IPTV account" << account << "not removed:" << errorOf(reply);
        if (ok)
            iptvChannelsChanged();
        if (ok && m_iptvWaiting.removeAll(account) > 0)
            emit iptvRefreshChanged();
        emit iptvDone(QStringLiteral("remove"), ok, ok ? QString() : errorOf(reply), account);
    });
    return sent;
}

bool Backend::iptvRefreshAccount(int account)
{
    const bool sent = iptvCall(QStringLiteral("iptvRefresh"), { { QStringLiteral("account"), account } },
                               [this, account](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        if (ok && m_iptvWaiting.removeAll(account) > 0)
            emit iptvRefreshChanged();   // loaded by hand: it no longer waits
        if (ok)
            qCInfo(lcBackend) << "IPTV refresh of account" << account << "started";
        else
            qCWarning(lcBackend) << "IPTV refresh of account" << account << "refused:" << errorOf(reply);
        emit iptvDone(QStringLiteral("refresh"), ok, ok ? QString() : errorOf(reply), account);
    });
    return sent;
}

bool Backend::iptvRefreshRunning() const
{
    const QVariant job = m_iptvRefresh.value(QStringLiteral("job"));
    return job.isValid() && !job.isNull();
}

void Backend::iptvLoadNext()
{
    if (m_iptvLoadAsked > 0 || m_iptvWaiting.isEmpty() || iptvRefreshRunning())
        return;
    const int account = m_iptvWaiting.first().toInt();
    m_iptvLoadAsked = account;
    const bool sent = iptvCall(QStringLiteral("iptvRefresh"), { { QStringLiteral("account"), account } },
                               [this, account](const QVariantMap &reply) {
        m_iptvLoadAsked = 0;
        const bool ok = !failedReply(reply);
        // "busy": another refresh got there first; this one keeps waiting for its end
        if (!ok && errorOf(reply) == QLatin1String("busy"))
            return;
        m_iptvWaiting.removeAll(account);
        emit iptvRefreshChanged();
        if (ok) {
            qCInfo(lcBackend) << "IPTV refresh of new account" << account << "started";
        } else {
            qCWarning(lcBackend) << "IPTV refresh of new account" << account << "refused:" << errorOf(reply);
            emit iptvDone(QStringLiteral("refresh"), false, errorOf(reply), account);
        }
        iptvLoadNext();   // a short one may be over already; otherwise its end starts the next
    });
    if (!sent)
        m_iptvLoadAsked = 0;
}

// Favourites, hidden channels and visible groups: personal choices the box keeps per profile (for now the
// box's "default" profile; later the bridge follows the active profile, DECISIONS "Profiles")
bool Backend::iptvSetFavorite(int account, const QString &key, bool on)
{
    return iptvCall(QStringLiteral("iptvSetFavorite"),
                    { { QStringLiteral("account"), account }, { QStringLiteral("key"), key }, { QStringLiteral("on"), on } },
                    [this, account](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        if (!ok)
            qCWarning(lcBackend) << "IPTV favourite not changed:" << errorOf(reply);
        else
            iptvChannelsChanged();
        emit iptvDone(QStringLiteral("favorite"), ok, ok ? QString() : errorOf(reply), account);
    });
}

bool Backend::iptvSetHidden(int account, const QString &key, bool on)
{
    return iptvCall(QStringLiteral("iptvSetHidden"),
                    { { QStringLiteral("account"), account }, { QStringLiteral("key"), key }, { QStringLiteral("on"), on } },
                    [this, account](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        if (!ok)
            qCWarning(lcBackend) << "IPTV hidden channel not changed:" << errorOf(reply);
        else
            iptvChannelsChanged();
        emit iptvDone(QStringLiteral("hidden"), ok, ok ? QString() : errorOf(reply), account);
    });
}

bool Backend::iptvSetGroupVisible(int account, const QString &group, bool visible)
{
    return iptvCall(QStringLiteral("iptvSetGroupVisible"),
                    { { QStringLiteral("account"), account }, { QStringLiteral("group"), group },
                      { QStringLiteral("visible"), visible } },
                    [this, account](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        if (!ok)
            qCWarning(lcBackend) << "IPTV group not changed:" << errorOf(reply);
        else
            iptvChannelsChanged();
        emit iptvDone(QStringLiteral("group"), ok, ok ? QString() : errorOf(reply), account);
    });
}

QVariantMap Backend::iptvRow(int account, const QVariantMap &row) const
{
    QVariantMap out = row;
    const QString key = row.value(QStringLiteral("key")).toString();
    out.insert(QStringLiteral("ref"), QStringLiteral("iptv:%1:%2").arg(account).arg(key));
    out.insert(QStringLiteral("account"), account);
    out.insert(QStringLiteral("accountName"), iptvAccount(account).value(QStringLiteral("name")).toString());
    const QString own = iptvPicon(account, key);
    out.insert(QStringLiteral("picon"), own.isEmpty() ? row.value(QStringLiteral("logo")).toString() : own);
    out.insert(QStringLiteral("iptv"), true);
    return out;
}

// SECURITY-RELEVANT: only the account and the channel key go to the box; it finds the stream itself
bool Backend::iptvPlay(const QVariantMap &channel)
{
    const int account = channel.value(QStringLiteral("account")).toInt();
    const QString key = channel.value(QStringLiteral("key")).toString();
    if (account <= 0 || key.isEmpty())
        return false;
    const QVariantMap row = iptvRow(account, channel);
    // One request at a time: a slow channel can hold the box up for seconds, and every extra press would open
    // the stream once more after it. The same channel again: already on its way. Another one: only the last waits.
    const QString ref = row.value(QStringLiteral("ref")).toString();
    if (!m_iptvPlayAsked.isEmpty()) {
        m_iptvPlayNext = ref == m_iptvPlayAsked ? QVariantMap() : channel;
        return true;
    }
    m_iptvPlayAsked = ref;
    setTuneProblem({});
    const bool sent = iptvCall(QStringLiteral("iptvPlay"), { { QStringLiteral("account"), account }, { QStringLiteral("key"), key } },
                               [this, row, account](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        m_iptvPlayAsked.clear();
        const QVariantMap next = std::exchange(m_iptvPlayNext, {});
        QString error = ok ? QString() : errorOf(reply);
        if (error == QLatin1String("unknown type"))
            error = QStringLiteral("not available");   // a bridge without IPTV playback (before step 4)
        if (ok) {
            QVariantMap playing = row;
            playing.insert(QStringLiteral("state"), QStringLiteral("playing"));
            // bridge 0.67: "starting" until GStreamer really plays (an older bridge sends none: "")
            playing.insert(QStringLiteral("phase"), cleanPhase(reply.value(QStringLiteral("phase")).toString()));
            const bool wasPlaying = !m_iptvPlaying.isEmpty();
            m_iptvPlaying = playing;
            qCInfo(lcBackend) << "IPTV playing: account" << account;
            if (!wasPlaying)
                iptvPictureChanged(true);
            emit iptvPlayingChanged();
        } else {
            qCWarning(lcBackend) << "IPTV play refused for account" << account << ":" << error;
            // Only this one comes after the box closed the old stream (one stream at a time): nothing
            // plays now. The box checks an expired account and the connection limit before closing it.
            if (!m_iptvPlaying.isEmpty() && error == QLatin1String("the stream could not be started")) {
                m_iptvPlaying.insert(QStringLiteral("state"), QStringLiteral("stopped"));
                emit iptvPlayingChanged();
            }
        }
        if (next.isEmpty() || !iptvPlay(next)) {
            emit iptvPlayDone(ok, error, row);   // not for a channel the viewer already left
            if (error == QLatin1String("recording"))
                emit iptvRefused(reply, row);
        }
    });
    if (!sent) {
        m_iptvPlayAsked.clear();
        qCWarning(lcBackend) << "IPTV play not sent: no connection to the box";
    }
    return sent;
}

void Backend::setTuneProblem(const QVariantMap &problem)
{
    ++m_tuneProblemCount;
    if (problem.value(QStringLiteral("kept")).toBool()) {
        // The old picture goes on: a message for a few seconds
        QTimer::singleShot(8000, this, [this, mine = m_tuneProblemCount] {
            if (mine == m_tuneProblemCount)
                setTuneProblem({});
        });
    }
    if (m_tuneProblem == problem)
        return;
    m_tuneProblem = problem;
    emit tuneProblemChanged();
}

bool Backend::iptvStop()
{
    m_iptvPlayNext.clear();
    if (m_iptvPlaying.isEmpty())
        return false;
    const int account = m_iptvPlaying.value(QStringLiteral("account")).toInt();
    iptvCall(QStringLiteral("iptvStop"), {}, [account](const QVariantMap &reply) {
        if (failedReply(reply) && errorOf(reply) != QLatin1String("unknown type"))
            qCWarning(lcBackend) << "IPTV stop for account" << account << "answered:" << errorOf(reply);
    });
    m_iptvPlaying.clear();
    qCInfo(lcBackend) << "IPTV stopped: account" << account;
    iptvPictureChanged(false);
    emit iptvPlayingChanged();
    return true;
}

void Backend::iptvSatelliteZap()
{
    m_iptvPlayNext.clear();
    if (m_iptvPlaying.isEmpty())
        return;
    qCInfo(lcBackend) << "IPTV ended: a satellite channel was chosen";
    m_iptvPlaying.clear();
    emit iptvPlayingChanged();
}

void Backend::iptvEndedEvent(int account, const QString &key, const QString &why)
{
    if (m_iptvPlaying.value(QStringLiteral("account")).toInt() != account
        || m_iptvPlaying.value(QStringLiteral("key")).toString() != key
        || m_iptvPlaying.value(QStringLiteral("state")).toString() != QLatin1String("playing"))
        return;
    qCInfo(lcBackend) << "IPTV stream ended: account" << account << why;
    m_iptvPlaying.insert(QStringLiteral("state"), QStringLiteral("stopped"));
    m_iptvPlaying.insert(QStringLiteral("why"), why == QLatin1String("start") || why == QLatin1String("recording") ? why : QStringLiteral("end"));
    emit iptvPlayingChanged();
    emit iptvStreamEnded(m_iptvPlaying);
}

void Backend::iptvPhaseEvent(int account, const QString &key, const QString &phase)
{
    if (m_iptvPlaying.value(QStringLiteral("account")).toInt() != account
        || m_iptvPlaying.value(QStringLiteral("key")).toString() != key
        || m_iptvPlaying.value(QStringLiteral("state")).toString() != QLatin1String("playing"))
        return;
    const QString now = cleanPhase(phase);
    const QString was = m_iptvPlaying.value(QStringLiteral("phase")).toString();
    if (now == was)
        return;
    qCInfo(lcBackend) << "IPTV account" << account << (now.isEmpty() ? QStringLiteral("playing") : now);
    m_iptvPlaying.insert(QStringLiteral("phase"), now);
    emit iptvPlayingChanged();
    if (now == QLatin1String("reconnecting"))
        emit iptvReconnecting(m_iptvPlaying);
}

// ---- IPTV players (bridge 0.66) ----

void Backend::loadIptvPlayer()
{
    iptvCall(QStringLiteral("iptvPlayer"), {}, [this](const QVariantMap &reply) {
        if (failedReply(reply))
            return;   // an older bridge: the rows and the panel stay hidden
        m_iptvPlayer = reply.value(QStringLiteral("player")).toMap();
        emit iptvPlayerChanged();
    });
}

bool Backend::setIptvPlayer(const QString &mode, bool remember)
{
    return iptvCall(QStringLiteral("iptvPlayerSet"), { { QStringLiteral("mode"), mode }, { QStringLiteral("remember"), remember } },
                    [this](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        if (ok) {
            m_iptvPlayer = reply.value(QStringLiteral("player")).toMap();
            emit iptvPlayerChanged();
        } else {
            qCWarning(lcBackend) << "IPTV player setting not changed:" << errorOf(reply);
        }
        emit iptvDone(QStringLiteral("player"), ok, ok ? QString() : errorOf(reply), 0);
    });
}

bool Backend::setIptvChannelPlayer(int account, const QString &key, const QString &player)
{
    return iptvCall(QStringLiteral("iptvChannelPlayer"),
                    { { QStringLiteral("account"), account }, { QStringLiteral("key"), key }, { QStringLiteral("player"), player } },
                    [this, account](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        if (ok) {
            m_iptvPlayer = reply.value(QStringLiteral("player")).toMap();
            emit iptvPlayerChanged();
        } else {
            qCWarning(lcBackend) << "IPTV channel player not changed:" << errorOf(reply);
        }
        emit iptvDone(QStringLiteral("player"), ok, ok ? QString() : errorOf(reply), account);
    });
}

bool Backend::resetIptvPlayers()
{
    return iptvCall(QStringLiteral("iptvPlayerReset"), {}, [this](const QVariantMap &reply) {
        const bool ok = !failedReply(reply);
        if (ok) {
            m_iptvPlayer = reply.value(QStringLiteral("player")).toMap();
            emit iptvPlayerChanged();
        }
        emit iptvDone(QStringLiteral("player"), ok, ok ? QString() : errorOf(reply), 0);
    });
}

void Backend::iptvPlayingFromBox(const QVariantMap &channel, bool tunerPlays)
{
    const int account = channel.value(QStringLiteral("account")).toInt();
    const QString key = channel.value(QStringLiteral("key")).toString();
    if (account <= 0 || key.isEmpty()) {
        // Something else plays (a timer, standby, the box's own remote): our stream has ended. A
        // "Stopped" notice (the stream could not be started) stays until a channel is picked, here or
        // from a phone, a reminder or a recording that takes the TV.
        const QString state = m_iptvPlaying.value(QStringLiteral("state")).toString();
        if (state == QLatin1String("playing") || (tunerPlays && state == QLatin1String("stopped"))) {
            qCInfo(lcBackend) << "IPTV ended: the box plays something else";
            m_iptvPlaying.clear();
            emit iptvPlayingChanged();
        }
        return;
    }
    if (m_iptvPlaying.value(QStringLiteral("account")).toInt() == account
        && m_iptvPlaying.value(QStringLiteral("key")).toString() == key
        && m_iptvPlaying.value(QStringLiteral("state")).toString() == QLatin1String("playing")) {
        // Bridge 0.26 also tells the channel's row in its group: the channel list reopens on it (bug 5).
        // Kept quietly (nothing on screen changes).
        if (channel.contains(QStringLiteral("groupIndex")))
            m_iptvPlaying.insert(QStringLiteral("groupIndex"), channel.value(QStringLiteral("groupIndex")));
        // bridge 0.67: a missed "iptvPhase" event is caught up here
        if (channel.contains(QStringLiteral("phase")))
            iptvPhaseEvent(account, key, channel.value(QStringLiteral("phase")).toString());
        return;
    }
    const bool wasPlaying = !m_iptvPlaying.isEmpty();
    QVariantMap playing = iptvRow(account, channel);
    playing.insert(QStringLiteral("state"), QStringLiteral("playing"));
    playing.insert(QStringLiteral("phase"), cleanPhase(channel.value(QStringLiteral("phase")).toString()));
    m_iptvPlaying = playing;
    qCInfo(lcBackend) << "IPTV playing (read from the box): account" << account;
    if (!wasPlaying)
        iptvPictureChanged(true);
    emit iptvPlayingChanged();
}

QVariantMap Backend::iptvStepChannel(const QVariantMap &zap, const QString &key, int step) const
{
    const int account = zap.value(QStringLiteral("account")).toInt();
    const QString filter = zap.value(QStringLiteral("filter"), QStringLiteral("all")).toString();
    const QString group = zap.value(QStringLiteral("group")).toString();
    if (account <= 0 || key.isEmpty() || step == 0)
        return {};
    QVariantList rows;
    bool complete = false;
    for (int page = 0;; ++page) {
        if (!iptvPageLoaded(account, filter, group, page * kIptvPage)) {
            iptvChannelPage(account, filter, group, page * kIptvPage);   // asks for it
            break;
        }
        const QVariantList items = iptvChannelPage(account, filter, group, page * kIptvPage);
        rows += items;
        if (items.size() < kIptvPage) {
            complete = true;
            break;
        }
    }
    int index = -1;
    for (int i = 0; i < rows.size(); ++i)
        if (rows.at(i).toMap().value(QStringLiteral("key")).toString() == key) {
            index = i;
            break;
        }
    if (index < 0)
        return complete ? QVariantMap() : QVariantMap { { QStringLiteral("pending"), true } };
    int next = index + step;
    if (next >= rows.size()) {
        if (!complete)
            return { { QStringLiteral("pending"), true } };
        next = 0;
    } else if (next < 0) {
        if (!complete)
            return { { QStringLiteral("edge"), QStringLiteral("first") } };
        next = int(rows.size()) - 1;
    }
    return iptvRow(account, rows.at(next).toMap());
}

void Backend::iptvRefreshEvent(const QVariantMap &refresh)
{
    const bool wasRunning = !m_iptvRefresh.value(QStringLiteral("job")).isNull()
                            && m_iptvRefresh.value(QStringLiteral("job")).isValid();
    const bool running = !refresh.value(QStringLiteral("job")).isNull() && refresh.value(QStringLiteral("job")).isValid();
    m_iptvRefresh = refresh;
    emit iptvRefreshChanged();
    if (wasRunning && !running) {
        const QVariantMap result = refresh.value(QStringLiteral("result")).toMap();
        if (result.value(QStringLiteral("ok")).toBool())
            qCInfo(lcBackend) << "IPTV refresh of account" << result.value(QStringLiteral("account")).toInt() << "done:"
                              << result.value(QStringLiteral("channels")).toInt() << "channels";
        else
            qCWarning(lcBackend) << "IPTV refresh of account" << result.value(QStringLiteral("account")).toInt()
                                 << "failed:" << result.value(QStringLiteral("error")).toString();
        // New lists and guide: forget what was read before
        m_iptvEpg.clear();
        m_iptvEpgAskedAt.clear();
        m_iptvGuide.clear();
        m_iptvGuideChannels.clear();
        m_iptvPicons.clear();
        ++m_iptvEpgRevision;
        emit iptvEpgChanged();
        iptvChannelsChanged();
    }
    if (!running)
        iptvLoadNext();
}

void Backend::iptvGuideChangedEvent()
{
    // After an EPG Import run channels without programmes may have them now (bridge 0.37.0)
    qCInfo(lcBackend) << "IPTV guide matches changed on the box";
    m_iptvEpg.clear();
    m_iptvEpgAskedAt.clear();
    m_iptvGuide.clear();
    m_iptvGuideChannels.clear();
    ++m_iptvEpgRevision;
    emit iptvEpgChanged();
    iptvChannelsChanged();   // "Match guide" lists the channels still without a guide
    iptvLoadNext();          // a new account refused as "busy" while the box was matching
}

void Backend::iptvChannelsChanged()
{
    ++m_iptvGeneration;
    m_iptvStaleGroups.insert(m_iptvGroups);
    m_iptvStalePages.insert(m_iptvPages);
    m_iptvGroups.clear();
    m_iptvGroupsLoading.clear();
    m_iptvPages.clear();
    m_iptvPagesLoading.clear();
    m_iptvSearch.clear();
    m_iptvSearchLoading.clear();
    m_iptvFavoritesLoaded = false;   // the old row stays until the new answer (no blank moment)
    m_iptvRecent.clear();
    m_iptvRecentLoading.clear();
    m_iptvFavoritesLoading = false;
    m_iptvAccountsLoading = false;
    loadIptvAccounts();
    ++m_iptvRevision;
    emit iptvChanged();
}

void Backend::iptvReset()
{
    m_iptvPlayNext.clear();
    if (!m_iptvPlaying.isEmpty()) {   // the connection came back: what plays is read again from the box
        m_iptvPlaying.clear();
        emit iptvPlayingChanged();
    }
    m_iptvFavorites.clear();
    m_iptvRecent.clear();
    m_iptvRecentLoading.clear();
    m_iptvStaleGroups.clear();
    m_iptvStalePages.clear();
    m_iptvAccounts.clear();
    m_iptvAccountsLoaded = false;
    m_iptvRefresh.clear();
    m_iptvWaiting.clear();   // the connection was lost: they load with OK in the IPTV app
    m_iptvLoadAsked = 0;
    m_iptvEpg.clear();
    m_iptvEpgAskedAt.clear();
    m_iptvEpgQueue.clear();
    m_iptvGuide.clear();
    m_iptvGuideLoading.clear();
    m_iptvGuideChannels.clear();
    m_iptvGuideChannelsLoading.clear();
    m_iptvPicons.clear();
    m_iptvPiconQueue.clear();
    emit iptvRefreshChanged();
    ++m_iptvEpgRevision;
    emit iptvEpgChanged();
    iptvChannelsChanged();
}
