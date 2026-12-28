#include "backend/FakeBackend.h"

#include <QDateTime>
#include <QTimer>

#include "logging/Log.h"

// Pretend timers for the PC: hard cases (very long names, a long Arabic title, midnight, repeats, off, done) and
// the answers the bridge gives (bridge/NoNameOSBridge/timers.py), with one tuner and the connections of the pretend
// IPTV accounts. Nothing is recorded.

namespace {
QString s(const char *text) { return QString::fromUtf8(text); }

bool overlaps(const QVariantMap &a, const QVariantMap &b)
{
    return a.value(s("begin")).toLongLong() < b.value(s("end")).toLongLong()
        && b.value(s("begin")).toLongLong() < a.value(s("end")).toLongLong();
}

// "iptv:<account>:<key>" -> the account, 0 for a channel of the box
int iptvAccountOf(const QVariantMap &timer)
{
    const QString ref = timer.value(s("ref")).toString();
    return ref.startsWith(s("iptv:")) ? ref.section(QLatin1Char(':'), 1, 1).toInt() : 0;
}
}

void FakeBackend::setTimerScenario(const QString &scenario)
{
    m_timerScenario = scenario;
    makeTimers();
    emit timersChanged();
}

// Which recordings hold a connection now (the bridge's iptv_record.holders)
void FakeBackend::countRecordings()
{
    m_iptv.recording.clear();
    for (const QVariant &t : std::as_const(m_timers))
        if (iptvAccountOf(t.toMap()) > 0 && (t.toMap().value(s("state")) == s("running") || t.toMap().value(s("state")) == s("prepared")))
            m_iptv.recording[iptvAccountOf(t.toMap())] << t;
}

void FakeBackend::makeTimers()
{
    m_timers.clear();
    const QVariantList fav = channels(s("fav")), arabic = channels(s("arabic"));
    const qint64 now = QDateTime::currentSecsSinceEpoch(), slot = now - now % 1800;
    const auto add = [&](const QVariant &channel, const QString &name, qint64 begin, qint64 end, const char *kind,
                         const char *state, int repeated = 0, bool late = false) {
        const QVariantMap c = channel.toMap();
        m_timers << QVariantMap { { s("id"), s("fake-%1").arg(++m_timerNext) }, { s("kind"), s(kind) },
            { s("state"), s(state) }, { s("name"), name }, { s("description"), QString() }, { s("ref"), c.value(s("ref")) },
            { s("channel"), c.value(s("name")) }, { s("begin"), begin }, { s("end"), end }, { s("repeated"), repeated },
            { s("eit"), QVariant() }, { s("late"), late }, { s("wake"), false } };
    };
    // Midnight after tomorrow (local time), for a recording that runs over it
    const qint64 midnight = QDateTime(QDate::currentDate().addDays(2), QTime(0, 0)).toSecsSinceEpoch();
    if (m_timerScenario.startsWith(s("iptv"))) {
        // "iptvTaken": Home Xtream should record, but another device has its connection; "iptvBusy": it records; "iptv2": another recording on it comes later;
        // "iptvWhy": every reason why nothing is recorded
        const QVariantList list = m_iptv.handle(s("iptvChannels"), { { s("account"), 1 } }).value(s("channels")).toList();
        const auto iptv = [&](int at) {
            const QVariantMap c = list.value(at).toMap();
            return QVariant(QVariantMap { { s("ref"), s("iptv:1:") + c.value(s("key")).toString() }, { s("name"), c.value(s("name")) } });
        };
        const auto last = [&](const char *key, const QVariant &value) {
            QVariantMap t = m_timers.last().toMap();
            t.insert(s(key), value);
            m_timers.last() = t;
        };
        if (m_timerScenario == s("iptvTaken")) {   // due, but another device has the connection
            add(iptv(2), s("Evening Film"), slot - 180, slot + 5400, "record", "prepared");
            last("problem", s("taken"));
        } else if (m_timerScenario == s("iptvBusy")) {
            add(iptv(2), s("برنامج وثائقي طويل عن تاريخ الملاحة في البحر الأبيض المتوسط وأساطيرها القديمة"), slot - 180, slot + 5400, "record", "running");
        } else if (m_timerScenario == s("iptvLater")) {
            add(iptv(2), s("Evening Film"), now + 3600, now + 9000, "record", "waiting");
        } else if (m_timerScenario == s("iptvWhy")) {
            int at = 0;
            for (const char *why : { "", "starting", "silent", "ended", "taken", "busy", "expired", "refused", "full", "drive", "gone", "player" }) {
                add(iptv(at), s("Programme %1").arg(at + 1), slot - 600 - at, slot + 5400, "record", at < 4 ? "running" : "waiting", 0, at > 1);
                last("problem", s(why));
                ++at;
            }
        }
        add(fav.at(1), s("The Lighthouse Keeper"), slot + 21600, slot + 25200, "record", "waiting");
    } else if (m_timerScenario == s("hundred")) {
        for (int i = 0; i < 100; ++i)
            add(i % 2 ? fav.at(i % 8) : arabic.at(i % 5),
                (i % 3 ? s("Episode %1") : s("الحلقة %1 من المسلسل الطويل جدا الذي لا ينتهي أبدا مهما طال الزمن")).arg(i + 1),
                slot + 7200 * (i + 1), slot + 7200 * (i + 1) + 3480, i % 7 ? "record" : "remind",
                i > 90 ? "off" : "waiting", i % 10 ? 0 : 31);
    } else if (m_timerScenario != s("empty") && m_timerScenario != s("noSignal")) {
        const bool late = m_timerScenario == s("late");
        add(fav.at(0), s("Evening News and Weather"), slot - 180, slot + 3900, "record", late ? "waiting" : "running", 0, late);
        add(fav.at(1), s("The Lighthouse Keeper"), slot + 7200 - 180, slot + 10800 + 300, "record", "waiting");
        if (m_timerScenario == s("two"))   // two timers in the way of a long recording
            add(arabic.at(0), s("سهرة خاصة"), slot + 11400, slot + 14400, "record", "waiting");
        add(fav.at(6), s("Football: Second Half and Interviews"), slot + 90000, slot + 90000, "remind", "waiting");
        add(arabic.at(3), s("برنامج وثائقي طويل عن تاريخ الملاحة في البحر الأبيض المتوسط وأساطيرها القديمة"), midnight - 2000, midnight + 3900, "record", "waiting", 31);
        add(fav.at(2), s("The Extraordinarily Long Title Of A Documentary Series About Trains, Part 14"), slot + 300000, slot + 303600, "record", "waiting", 64);
        add(fav.at(4), QString(), slot + 400000, slot + 403600, "record", "off", 5);
        add(fav.at(3), s("Morning Cartoons"), slot - 90000, slot - 86000, "record", "done", 0, late);
    }
    countRecordings();
}

QVariantMap FakeBackend::timers() const
{
    QVariantMap drive { { s("state"), s("ok") }, { s("free"), 160.0e9 }, { s("total"), 500.0e9 }, { s("fat"), false } };
    if (m_timerScenario == s("noDrive"))
        drive = { { s("state"), s("none") } };
    else if (m_timerScenario == s("driveFull"))
        drive = { { s("state"), s("ok") }, { s("free"), 0.0 }, { s("total"), 31.0e9 }, { s("fat"), true } };
    else if (m_timerScenario == s("network"))
        drive = { { s("state"), s("unknown") } };
    else if (m_timerScenario == s("fat"))
        drive = { { s("state"), s("ok") }, { s("free"), 444.0e6 }, { s("total"), 972.0e6 }, { s("fat"), true } };
    return { { s("loaded"), true }, { s("timers"), m_timers }, { s("drive"), drive },
             { s("margins"), QVariantMap { { s("before"), 3 }, { s("after"), 5 } } } };
}

QVariantMap FakeBackend::timerAnswer(const QString &what, const QVariantMap &fields)
{
    if (m_timerScenario == s("refuse"))
        return { { s("error"), s("not UI owner") } };
    // Like the box: only the timer with this number, channel and start time
    const auto find = [this](const QVariantMap &wanted) {
        for (int i = 0; i < m_timers.size(); ++i) {
            const QVariantMap t = m_timers.at(i).toMap();
            if (t.value(s("id")) == wanted.value(s("id")) && t.value(s("ref")) == wanted.value(s("ref"))
                && t.value(s("begin")).toLongLong() == wanted.value(s("begin")).toLongLong())
                return i;
        }
        return -1;
    };
    int at = -1;
    if (what != s("add")) {
        at = find(fields.value(s("timer")).toMap());
        if (at < 0)
            return { { s("error"), s("timer not found") } };
    }
    QVariantMap t = at < 0 ? QVariantMap() : m_timers.at(at).toMap();
    if (what == s("delete")) {
        m_timers.removeAt(at);
        return {};
    }
    if (what == s("stop")) {
        // A repeating one: only this run ends, the next one waits
        if (t.value(s("repeated")).toInt() == 0) {
            m_timers.removeAt(at);
            return {};
        }
        t.insert(s("state"), s("waiting"));
        t.insert(s("begin"), t.value(s("begin")).toLongLong() + 86400);
        t.insert(s("end"), t.value(s("end")).toLongLong() + 86400);
        m_timers[at] = t;
        return {};
    }
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    if (what == s("skip")) {
        if (t.value(s("repeated")).toInt() == 0)
            t.insert(s("state"), s("off"));
        else
            for (const char *key : { "begin", "end" })
                t.insert(s(key), t.value(s(key)).toLongLong() + 86400);
        m_timers[at] = t;
        return { { s("timer"), t } };
    }
    if (what == s("turn")) {
        t.insert(s("state"), fields.value(s("on")).toBool() ? s("waiting") : s("off"));
    } else {
        for (const char *key : { "kind", "ref", "name", "description", "eit", "begin", "end", "repeated", "wake" })
            t.insert(s(key), fields.value(s(key)));
        t.insert(s("channel"), iptvAccountOf(t) > 0 ? m_iptv.channelName(iptvAccountOf(t), t.value(s("ref")).toString().section(QLatin1Char(':'), 2))
                                                    : channel(t.value(s("ref")).toString()).value(s("name")));
        t.insert(s("late"), false);
        if (at < 0) {
            t.insert(s("id"), s("fake-%1").arg(++m_timerNext));
            const bool due = t.value(s("begin")).toLongLong() <= now, late = due && m_timerScenario == s("noSignal");
            t.insert(s("state"), due && !late ? s("running") : s("waiting"));
            t.insert(s("late"), late);
            if (due && iptvAccountOf(t) > 0)
                t.insert(s("problem"), s("starting"));   // until data comes
        }
        if (at < 0 && m_timerScenario == s("noDrive") && t.value(s("kind")) == s("record")
            && (t.value(s("begin")).toLongLong() <= now + 60 || !fields.value(s("saveAnyway")).toBool()))
            return { { s("error"), s("no drive") } };
    }
    QVariantList left = m_timers;
    for (const QVariant &other : fields.value(s("turnOff")).toList()) {
        const int i = find(other.toMap());
        if (i < 0)
            return { { s("error"), s("timer not found") } };
        QVariantMap o = left.at(i).toMap();
        o.insert(s("state"), s("off"));
        left[i] = o;
    }
    QVariantList conflict;
    for (const QVariant &v : left) {
        const QVariantMap o = v.toMap();
        const QString state = o.value(s("state")).toString();
        if (t.value(s("state")) != s("off") && o.value(s("id")) != t.value(s("id")) && state != s("off") && state != s("done")
            && o.value(s("kind")) == s("record") && o.value(s("ref")) != t.value(s("ref")) && overlaps(o, t)
            && iptvAccountOf(o) == iptvAccountOf(t))   // TV and IPTV never stand in each other's way
            conflict << o;
    }
    const int account = iptvAccountOf(t), allowed = m_iptv.connections(account);
    if (account > 0 && conflict.size() >= allowed)
        return { { s("error"), s("conflict") }, { s("conflict"), conflict }, { s("connections"), allowed } };
    if (account == 0 && !conflict.isEmpty())
        return { { s("error"), s("conflict") }, { s("conflict"), conflict } };
    if (account > 0 && t.value(s("state")) == s("running") && m_iptv.playingAccount() == account && conflict.size() + 2 > allowed) {
        if (!fields.value(s("closeLive")).toBool())
            return { { s("error"), s("connection") }, { s("connections"), allowed } };
        const QString key = m_iptv.playingInfo().value(s("key")).toString();
        m_iptv.stopPlaying();
        iptvEndedEvent(account, key, s("recording"));
    }
    if (at < 0)
        left << t;
    else
        left[at] = t;
    m_timers = left;
    return { { s("timer"), t } };
}

bool FakeBackend::timerRequest(const QString &what, const QVariantMap &fields)
{
    // Like the box: the answer comes a moment later
    QTimer::singleShot(150, this, [this, what, fields] {
        const QVariantMap answer = timerAnswer(what, fields);
        countRecordings();
        qCInfo(lcBackend) << "Timer (fake):" << what << answer.value(s("error")).toString();
        emit timersChanged();
        emit timerDone(what, !answer.contains(s("error")), answer);
    });
    return true;
}
