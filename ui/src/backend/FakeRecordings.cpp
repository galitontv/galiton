#include "backend/FakeBackend.h"

#include <QDateTime>
#include <QTimer>

// Pretend recordings for the PC: hard cases (very long names, a long Arabic title, no channel, last year, length not
// known) and the answers the bridge gives (bridge/NoNameOSBridge/recordings.py). Nothing is on a drive.

namespace {
QString s(const char *text) { return QString::fromUtf8(text); }
}

void FakeBackend::setRecordingScenario(const QString &scenario)
{
    m_recordingScenario = scenario;
    m_recordings.clear();
    m_stoppedAt.clear();
    m_recordingState.clear();
    emit recordingsChanged();
}

void FakeBackend::loadRecordings(bool fresh)
{
    // Like the box: "reading" at once, the list a moment later
    if (!fresh)
        return;
    m_recordings.insert(s("reading"), true);
    emit recordingsChanged();
    QTimer::singleShot(200, this, [this] { makeRecordings(); });
}

void FakeBackend::makeRecordings()
{
    const QString scenario = m_recordingScenario;
    if (scenario == s("loading"))
        return;
    if (scenario == s("noAnswer")) {
        m_recordings = { { s("failed"), true } };
        emit recordingsChanged();
        return;
    }
    QVariantList items, deleted;
    int number = 0;
    const bool tight = scenario == s("full");
    const QVariantList fav = channels(s("fav")), arabic = channels(s("arabic"));
    const qint64 now = QDateTime::currentSecsSinceEpoch(), day = 86400;
    const auto add = [&](const QVariant &channel, const QString &name, const QString &description, qint64 begin, int length,
                         int position, double size, qint64 until = 0, bool isDeleted = false) {
        const QVariantMap c = channel.toMap();
        const QString id = s("rec-%1").arg(++number), state = m_recordingState.value(id);
        if (state == s("erased"))
            return;
        if (state == s("deleted")) {
            isDeleted = true;
            until = now + 8 * day - 1;
        } else if (state == s("restored")) {
            isDeleted = false;
            until = 0;
        } else if (state == s("stopped")) {
            until = 0;
        }
        (isDeleted ? deleted : items) << QVariantMap { { s("id"), id }, { s("name"), name }, { s("description"), description },
            { s("ref"), c.value(s("ref"), QString()) }, { s("channel"), c.value(s("name"), QString()) }, { s("begin"), begin },
            { s("length"), length }, { s("position"), m_stoppedAt.value(id, position) }, { s("size"), size }, { s("until"), until }, { s("tight"), tight } };
    };
    const auto with = [](const QVariant &item, const QString &problem) {
        QVariantMap m = item.toMap();
        m.insert(s("problem"), problem);
        return QVariant(m);
    };
    if (scenario == s("many")) {
        for (int i = 0; i < 500; ++i)
            add(i % 2 ? fav.at(i % 8) : arabic.at(i % 5), (i % 3 ? s("Episode %1") : s("الحلقة %1 من المسلسل الطويل جدا")).arg(i + 1), QString(),
                now - 7200 * (i + 1), 3480, i % 4 ? -1 : 3480 / (i % 5 + 1), 4.1e9);
    } else if (scenario.isEmpty() || scenario == s("silent") || scenario == s("full") || scenario == s("network")
               || scenario == s("gone") || scenario == s("busy") || scenario == s("noPlay") || scenario == s("noReply")
               || scenario == s("noData") || scenario == s("failed") || scenario == s("hangs") || scenario == s("driveFull")) {
        add(fav.at(0), s("Evening News and Weather"), s("The news of the day, then the weather for the week."), now - 1440, 1430, -1, 1.7e9, now + 2700);
        if (scenario == s("noData")) {   // two IPTV channels: one begins just now, one sends nothing any more
            const QVariant first = QVariantMap { { s("ref"), s("iptv:1:x102") }, { s("name"), s("Arena Sport 2") } };
            add(first, s("Football: Second Half and Interviews"), QString(), now - 5, 0, -1, 0, now + 5400);
            items.last() = with(items.last(), s("starting"));
            add(arabic.at(3), s("برنامج وثائقي طويل عن تاريخ الملاحة في البحر الأبيض المتوسط وأساطيرها القديمة"), QString(), now - 1800, 1500, -1, 1.1e9, now + 5400);
            items.last() = with(items.last(), s("silent"));
        }
        add(fav.at(1), s("The Lighthouse Keeper"), s("Drama"), now - day, 6780, 1450, 8.3e9);
        add(arabic.at(3), s("برنامج وثائقي طويل عن تاريخ الملاحة في البحر الأبيض المتوسط وأساطيرها القديمة"),
            s("رحلة بين الموانئ القديمة وحكايات البحارة"), now - day - 9000, 5880, -1, 7.2e9);
        add(fav.at(2), s("The Extraordinarily Long Title Of A Documentary Series About Trains, Part 14"), s("Part 14 of 26"), now - 3 * day, 3180, -1, 3.9e9);
        add(fav.at(6), s("Football: Second Half and Interviews"), QString(), now - 11 * day, 4200, 2690, 5.1e9);
        add(fav.at(3), s("Morning Cartoons"), QString(), now - 13 * day, 4080, 4060, 2.2e9);
        add(QVariantMap(), s("20250102 2015 - Old channel - A film"), QString(), now - 400 * day, 0, 700, 640.0e6);   // channel and length not known
    }
    if (scenario != s("many") && scenario != s("empty") && scenario != s("noDrive") && scenario != s("dead") && scenario != s("driveFull")) {
        number = 100;
        add(fav.at(6), s("Winter Sports Live"), QString(), now - 5 * day, 7500, -1, 9.1e9, now + 8 * day - 600, true);
        add(fav.at(0), s("Evening News and Weather"), s("The news of the day, then the weather for the week."), now - 6 * day, 2280, 400, 2.8e9, now + 5 * day + 600, true);
        add(arabic.at(3), s("برنامج وثائقي طويل عن تاريخ الملاحة في البحر الأبيض المتوسط وأساطيرها القديمة"), QString(), now - 14 * day, 5880, -1, 7.2e9, now + 3600, true);
    }
    QVariantMap drive { { s("state"), s("ok") }, { s("network"), false }, { s("mount"), s("/media/hdd") }, { s("free"), 212.0e9 }, { s("total"), 500.0e9 } };
    if (scenario == s("noDrive"))
        drive = { { s("state"), s("none") } };
    else if (scenario == s("dead"))
        drive = { { s("state"), s("failed") } };
    else if (scenario == s("full"))
        drive = { { s("state"), s("ok") }, { s("network"), false }, { s("mount"), s("/media/usb") }, { s("free"), 2.6e9 }, { s("total"), 31.0e9 } };
    else if (scenario == s("driveFull"))   // Enigma2 recorded until the last byte
        drive = { { s("state"), s("ok") }, { s("network"), false }, { s("mount"), s("/media/usb") }, { s("free"), 0.0 }, { s("total"), 31.0e9 } };
    else if (scenario == s("network"))
        drive = { { s("state"), s("ok") }, { s("network"), true }, { s("mount"), QString() }, { s("free"), 2.4e12 }, { s("total"), 4.0e12 } };
    const bool silent = scenario == s("silent") || scenario == s("dead");
    m_recordings = { { s("loaded"), true }, { s("reading"), false }, { s("silent"), silent }, { s("recordings"), items },
                     { s("deleted"), deleted }, { s("days"), 8 },
                     { s("drive"), drive }, { s("more"), scenario == s("many") } };
    emit recordingsChanged();
}

// No player on the PC: the stand-in screen of every handover. Leaving it counts as ten minutes watched.
bool FakeBackend::playRecording(const QString &id, bool fromStart)
{
    const QHash<QString, QString> refused { { s("gone"), s("recording not found") }, { s("busy"), s("busy") },
                                            { s("noPlay"), s("could not open") }, { s("noReply"), s("no answer") } };
    if (refused.contains(m_recordingScenario)) {
        QTimer::singleShot(200, this, [this, error = refused.value(m_recordingScenario)] { emit handoverFailed(s("player"), error); });
        return true;
    }
    int position = 0;
    for (const QVariant &item : m_recordings.value(s("recordings")).toList()) {
        if (item.toMap().value(s("id")).toString() == id)
            position = qMax(0, item.toMap().value(s("position")).toInt());
    }
    m_playedRecording = id;
    m_stoppedAt[id] = fromStart ? 0 : position;
    return handover(s("player"));
}

// Like the box: refused at once or done a moment later
bool FakeBackend::recordingRequest(const QString &what, const QString &id, bool stop)
{
    const QHash<QString, QString> refused { { s("gone"), s("recording not found") }, { s("busy"), s("busy") },
                                            { s("failed"), what == s("stop") ? s("not stopped") : s("failed") }, { s("noReply"), s("no answer") } };
    if (m_recordingScenario == s("noPlay"))
        return false;
    if (m_recordingScenario == s("hangs"))
        return true;
    QString error = m_recordingScenario == s("driveFull") && what == s("delete") ? s("drive full") : refused.value(m_recordingScenario);
    for (const QVariant &item : m_recordings.value(s("recordings")).toList()) {
        if (error.isEmpty() && what == s("delete") && !stop && item.toMap().value(s("id")) == id && item.toMap().value(s("until")).toLongLong() > 0)
            error = s("recording now");
    }
    QTimer::singleShot(200, this, [this, what, id, error] {
        if (error.isEmpty())
            m_recordingState[id] = what == s("delete") ? s("deleted") : what == s("restore") ? s("restored") : what == s("erase") ? s("erased") : s("stopped");
        emit recordingDone(what, id, error);
    });
    return true;
}

void FakeBackend::loadRecordingInfo(const QString &id)
{
    const QString text = id == s("rec-2")
        ? s("An old lighthouse keeper returns to the island after twenty years and finds the lamp still burning, though nobody can say who lights it every night. "
            "The harbour master keeps a list of the ships that never arrived, and the names on it are getting younger. "
            "A quiet story about memory, the sea and the people who stay behind, filmed on the coast over three winters. With music by the village choir.")
        : QString();
    QTimer::singleShot(100, this, [this, id, text] { emit recordingInfo(id, text); });
}
