#include "backend/FakeBackend.h"
#include <QDir>
#include <QDirIterator>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include "design/Styles.h"

#include <QDateTime>

#include <algorithm>
#include <cmath>
#include <QTimer>

#include "logging/Log.h"
#include "backend/AppIconImages.h"
#include "backend/StoreImages.h"

#include <QBuffer>
#include <QCryptographicHash>
#include <QImage>
#include <QPainter>

#include <QDateTime>

namespace {
constexpr int kLargeBouquetSize = 2500;
// Large mode (speed tests): a real box had 76 bouquets and 6,118 channels; this is about twice that.
constexpr int kHugeBouquetSize = 12000;
constexpr int kExtraBouquets = 76;
constexpr qint64 kSlot = 30 * 60;   // every fake programme is 30 minutes long

QVariantMap programme(const QString &title, qint64 start, const QString &description)
{
    return {
        { QStringLiteral("title"), title },
        { QStringLiteral("start"), start },
        { QStringLiteral("end"), start + kSlot },
        { QStringLiteral("description"), description },
    };
}
}

FakeBackend::FakeBackend(bool large, QObject *parent)
    : Backend(parent)
{
    // Favourites: a short, hand-made list with one of each hard case.
    QStringList favourites;
    favourites << addChannel(QStringLiteral("Nova One HD"), true, false, EpgFull)
               << addChannel(QStringLiteral("Arena Sport 2"), true, true, EpgFull)
               << addChannel(QStringLiteral("The Extraordinarily Long Channel Name That Never Seems To End HD"), true, false, EpgLongTitles)
               << addChannel(QStringLiteral("قناة الأخبار العربية المباشرة على مدار الساعة"), false, false, EpgLongTitles)
               << addChannel(QStringLiteral("Cine+ Première"), true, true, EpgNowOnly)
               << addChannel(QStringLiteral("Docu World"), false, false, EpgEmpty)
               << addChannel(QStringLiteral("Télé Région Provence-Alpes-Côte d'Azur"), false, false, EpgFull)
               << addChannel(QStringLiteral("X"), false, false, EpgEmpty);
    addBouquet(QStringLiteral("fav"), QStringLiteral("Favourites"), favourites);

    const QStringList arabicNames = {
        QStringLiteral("الجزيرة الوثائقية"),
        QStringLiteral("قناة الدراما"),
        QStringLiteral("الرياضية ١"),
        QStringLiteral("قناة الأطفال والعائلة للبرامج التعليمية الممتعة"),
        QStringLiteral("تونس الوطنية"),
    };
    QStringList arabic;
    for (int i = 0; i < arabicNames.size(); ++i)
        arabic << addChannel(arabicNames.at(i), i % 2 == 0, false, EpgKind(i % 4));
    addBouquet(QStringLiteral("arabic"), QStringLiteral("القنوات العربية"), arabic);

    addBouquet(QStringLiteral("empty"), QStringLiteral("Empty bouquet"), {});

    // Large list to check that scrolling stays smooth.
    QStringList all = favourites + arabic;
    // IPTV lists tag names with circled letters our fonts lack: shown without them
    all << addChannel(QStringLiteral("Kanali 7 Ⓢ"), false, false, EpgEmpty)
        << addChannel(QStringLiteral("Ⓜ News 24 Ⓢ Ⓜ"), false, false, EpgNowOnly);
    const int size = large ? kHugeBouquetSize : kLargeBouquetSize;
    for (int i = all.size(); i < size; ++i)
        all << addChannel(QStringLiteral("Test Channel %1").arg(i + 1), i % 3 == 0, i % 5 == 0, EpgKind(i % 4));
    addBouquet(QStringLiteral("all"), QStringLiteral("All channels"), all);

    // Channel lists step (setup wizard): internet-only and mixed lists, a very long Arabic name, a
    // very long Latin name, and enough small lists (40 in all) for the cards to scroll.
    QStringList internet;
    for (int i = 1; i <= 6; ++i)
        internet << addInternetChannel(QStringLiteral("Test Internet %1").arg(i));
    addBouquet(QStringLiteral("internet"), QStringLiteral("My internet channels"), internet);
    addBouquet(QStringLiteral("mixed"), QStringLiteral("قائمة القنوات المفضلة للعائلة بأكملها في عطلة نهاية الأسبوع"),
               arabic.mid(0, 3) + internet.mid(0, 2));
    addBouquet(QStringLiteral("longname"), QStringLiteral("A Channel List With A Remarkably Long Name That Will Not Fit On Its Card"),
               all.mid(40, 12));
    for (int b = 0; !large && m_bouquets.size() < 40; ++b)
        addBouquet(QStringLiteral("list%1").arg(b), QStringLiteral("Test list %1").arg(b + 1), all.mid(100 + b * 7, 1 + b % 20));

    // Large mode: many bouquets of different sizes, made of channels from the big list.
    for (int b = 0; large && b < kExtraBouquets; ++b) {
        const int count = 20 + (b * 37) % 300;
        addBouquet(QStringLiteral("extra%1").arg(b), QStringLiteral("Test bouquet %1").arg(b + 1),
                   all.mid((b * 151) % (size - count), count));
    }

    // Pretend IPTV refresh: one step every 0.7 s, sent as the box's "iptvRefresh" events
    m_iptvSteps.setInterval(700);
    connect(&m_iptvSteps, &QTimer::timeout, this, [this] {
        if (!m_iptv.advance())
            m_iptvSteps.stop();
        iptvRefreshEvent(m_iptv.status());
    });

    m_current = favourites.first();
    makeTimers();
    qCInfo(lcBackend) << "FakeBackend ready:" << m_bouquets.size() << "bouquets,"
                      << m_channels.size() << "channels";
}

// No picons are bundled: users bring their own. Made-up test logos check the tile:
// a wide one, a tall dark one, and one that fails to load (the name tile shows).
static QString testPicon(int number)
{
    switch (number) {
    case 1: return QStringLiteral("qrc:/assets/test/logo-wide.png");
    case 5: return QStringLiteral("qrc:/assets/test/logo-tall.png");
    case 8: return QStringLiteral("qrc:/assets/test/missing.png");
    default: return QString();
    }
}

QString FakeBackend::addChannel(const QString &name, bool hd, bool encrypted, EpgKind epg)
{
    const int number = m_channels.size() + 1;
    // Shaped like an Enigma2 service reference, but not a real one.
    const QString ref = QStringLiteral("1:0:19:%1:1:1:0:0:0:0:").arg(QString::number(number, 16).toUpper());
    m_channels.insert(ref, {
        { QStringLiteral("ref"), ref },
        { QStringLiteral("name"), displayName(name) },
        { QStringLiteral("number"), number },
        { QStringLiteral("picon"), testPicon(number) },
        { QStringLiteral("hd"), hd },
        { QStringLiteral("encrypted"), encrypted },
    });
    m_epg.insert(ref, epg);
    return ref;
}

QString FakeBackend::addInternetChannel(const QString &name)
{
    const int number = m_channels.size() + 1;
    const QString ref = QStringLiteral("4097:0:1:%1:0:0:0:0:0:0:http%3a//192.0.2.10/test%2.ts:").arg(
                            QString::number(number, 16).toUpper(), QString::number(number)) + name;
    m_channels.insert(ref, {
        { QStringLiteral("ref"), ref },
        { QStringLiteral("name"), displayName(name) },
        { QStringLiteral("number"), number },
        { QStringLiteral("picon"), QString() },
        { QStringLiteral("hd"), false },
        { QStringLiteral("encrypted"), false },
    });
    m_epg.insert(ref, EpgEmpty);
    return ref;
}

void FakeBackend::addBouquet(const QString &id, const QString &name, const QStringList &refs)
{
    m_bouquetRefs.insert(id, refs);
    m_bouquets << QVariantMap{
        { QStringLiteral("id"), id },
        { QStringLiteral("name"), name },
        { QStringLiteral("type"), QStringLiteral("tv") },
        { QStringLiteral("count"), refs.size() },
    };
}

QVariantList FakeBackend::bouquets() const
{
    return m_bouquets;
}

QVariantList FakeBackend::channels(const QString &bouquetId) const
{
    QVariantList list;
    if (!m_bouquetRefs.contains(bouquetId)) {
        qCWarning(lcBackend) << "Unknown bouquet" << bouquetId;
        return list;
    }
    const QStringList refs = m_bouquetRefs.value(bouquetId);
    list.reserve(refs.size());
    for (const QString &ref : refs)
        list << m_channels.value(ref);
    return list;
}

QVariantMap FakeBackend::channel(const QString &ref) const
{
    return m_channels.value(ref);
}

QVariantMap FakeBackend::nowNext(const QString &ref) const
{
    QVariantMap result{ { QStringLiteral("now"), QVariantMap() }, { QStringLiteral("next"), QVariantMap() } };
    const EpgKind epg = m_epg.value(ref, EpgEmpty);
    if (epg == EpgEmpty)
        return result;

    const qint64 now = QDateTime::currentSecsSinceEpoch();
    const qint64 start = now - now % kSlot;
    const int number = m_channels.value(ref).value(QStringLiteral("number")).toInt();

    if (epg == EpgLongTitles) {
        const QString title = number % 2
            ? QStringLiteral("المسلسل الرمضاني الطويل جداً: الحلقة الأخيرة من الموسم الثالث")
            : QStringLiteral("The Extraordinarily Long Documentary Title That Never Seems To End: Part Two");
        result[QStringLiteral("now")] = programme(title, start, QStringLiteral("A very long description. ").repeated(20));
    } else {
        result[QStringLiteral("now")] = programme(QStringLiteral("Evening news"), start, QStringLiteral("Today's headlines."));
    }
    if (epg != EpgNowOnly)
        result[QStringLiteral("next")] = programme(QStringLiteral("Match of the week"), start + kSlot, QString());
    return result;
}

QVariantList FakeBackend::upcoming(const QString &ref) const
{
    const EpgKind epg = m_epg.value(ref, EpgEmpty);
    if (epg == EpgEmpty || epg == EpgNowOnly)
        return {};
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    const qint64 start = now - now % kSlot + kSlot;
    return {
        programme(QStringLiteral("Match of the week"), start, QString()),
        programme(epg == EpgLongTitles
                      ? QStringLiteral("Late Night Talk Show With Very Special Guests From Around The World")
                      : QStringLiteral("Weather"), start + kSlot, QString()),
    };
}

// Programme lengths differ per channel (30, 60 or 90 minutes) so the grid
// has blocks of several sizes. Same hard cases as nowNext.
QVariantMap FakeBackend::guide(const QString &bouquetId, qint64 from, qint64 to, int page) const
{
    QVariantMap result;
    if (page < 0)
        return result;
    for (const QString &ref : m_bouquetRefs.value(bouquetId).mid(page * kGuidePage, kGuidePage)) {
        const EpgKind epg = m_epg.value(ref, EpgEmpty);
        if (epg == EpgEmpty)
            continue;
        const int number = m_channels.value(ref).value(QStringLiteral("number")).toInt();
        const qint64 length = kSlot * (1 + number % 3);
        const qint64 now = QDateTime::currentSecsSinceEpoch();
        QVariantList list;
        for (qint64 start = from - from % length; start < to; start += length) {
            const bool isNow = start <= now && now < start + length;
            if (epg == EpgNowOnly && !isNow)
                continue;
            QString title = epg == EpgLongTitles
                ? (number % 2 ? QStringLiteral("المسلسل الرمضاني الطويل جداً: الحلقة %1 من الموسم الثالث").arg(start / length % 30 + 1)
                              : QStringLiteral("The Extraordinarily Long Documentary Title That Never Seems To End: Part %1").arg(start / length % 9 + 1))
                : QStringLiteral("Programme %1").arg(start / length % 100);
            QVariantMap item = programme(title, start, QStringLiteral("A description of this programme. ").repeated(number % 4 + 1));
            item[QStringLiteral("end")] = start + length;
            list << item;
        }
        result.insert(ref, list);
    }
    return result;
}

// Hard cases: tuner channels with and without signal values, encrypted ones with ECM.
QVariantMap FakeBackend::serviceInfo(const QString &ref) const
{
    const QVariantMap channel = m_channels.value(ref);
    if (channel.isEmpty())
        return {};
    const int number = channel.value(QStringLiteral("number")).toInt();
    const bool missing = m_infobarScenario == QLatin1String("noSignal") || number % 3 == 0;
    const bool terrestrial = m_infobarScenario == QLatin1String("terrestrial");
    const bool zero = m_infobarScenario == QLatin1String("zeroSignal");
    const bool uhd = m_infobarScenario == QLatin1String("uhd");
    return {
        { QStringLiteral("source"), terrestrial || number % 7 == 0 ? QString() : QStringLiteral("19.2°E") },
        { QStringLiteral("snr"), missing ? QString() : QStringLiteral("13.1 dB") },
        { QStringLiteral("ecm"), channel.value(QStringLiteral("encrypted")).toBool() ? QStringLiteral("118 ms") : QString() },
        { QStringLiteral("snrPercent"), missing ? QVariant() : QVariant(zero ? 0 : 86) },
        { QStringLiteral("snrDb"), missing ? QVariant() : QVariant(zero ? 0.0 : 13.1) },
        { QStringLiteral("strength"), missing ? QVariant() : QVariant(zero ? 0 : 64) },
        { QStringLiteral("ber"), missing ? QVariant() : QVariant(zero ? 0 : number % 5 == 0 ? 14 : 0) },
        { QStringLiteral("txt"), number % 2 == 1 },
        { QStringLiteral("hbbtv"), number % 3 == 0 },
        { QStringLiteral("video"), m_infobarScenario == QLatin1String("noVideo") ? QVariantMap() : QVariantMap { { QStringLiteral("width"), uhd ? 3840 : channel.value(QStringLiteral("hd")).toBool() ? 1920 : 720 },
                                                  { QStringLiteral("height"), uhd ? 2160 : channel.value(QStringLiteral("hd")).toBool() ? 1080 : 576 },
                                                  { QStringLiteral("wide"), number % 6 != 0 } } },
    };
}

QVariantMap FakeBackend::playingVideo() const
{
    if (m_infobarScenario == QLatin1String("noVideo") || m_iptv.playingInfo().isEmpty())
        return {};
    return { { QStringLiteral("width"), 1920 }, { QStringLiteral("height"), 1080 }, { QStringLiteral("wide"), true },
             { QStringLiteral("fps"), 25 } };
}

void FakeBackend::setInfobarScenario(const QString &scenario)
{
    m_infobarScenario = scenario;
    m_tunerSignal.clear();
    emit tunerSignalChanged();
    notifyEpgChanged();
}

bool FakeBackend::zap(const QString &ref)
{
    if (!m_channels.contains(ref)) {
        qCWarning(lcBackend) << "Zap refused, unknown channel" << ref;
        return false;
    }
    if (ref == m_current)
        return true;
    m_current = ref;
    emit tracksChanged();
    qCInfo(lcBackend) << "Zapped to" << m_channels.value(ref).value(QStringLiteral("name")).toString() << ref;
    m_iptv.stopPlaying();
    iptvSatelliteZap();
    emit currentChanged();
    return true;
}

void FakeBackend::iptvPictureChanged(bool iptvPlaying)
{
    if (iptvPlaying && !m_current.isEmpty()) {
        m_current.clear();
        emit tracksChanged();
        emit currentChanged();
    }
}

// No Enigma2 on the PC: the UI shows a stand-in screen instead.
bool FakeBackend::handover(const QString &screen)
{
    if (screen.isEmpty()) {
        qCWarning(lcBackend) << "Handover refused, no screen given";
        return false;
    }
    if (!m_handover.isEmpty()) {
        qCWarning(lcBackend) << "Handover refused," << m_handover << "is already open";
        return false;
    }
    if (screen == QLatin1String("multiboot") && m_update.value(QStringLiteral("job")).toString() == QLatin1String("install")) {
        QTimer::singleShot(0, this, [this, screen] { emit handoverFailed(screen, QStringLiteral("installing")); });
        return true;
    }
    m_handover = screen;
    qCInfo(lcBackend) << "Handover to Enigma2 screen" << screen;
    emit handoverChanged();
    return true;
}

void FakeBackend::endHandover()
{
    if (m_handover.isEmpty())
        return;
    qCInfo(lcBackend) << "Handover ended, back from" << m_handover;
    if (m_handover == QLatin1String("scan") || m_handover == QLatin1String("manualscan"))
        m_scanned = true;   // the scan step then shows channels found
    if (m_handover == QLatin1String("player"))
        m_stoppedAt[m_playedRecording] += 600;   // ten minutes watched
    m_handover.clear();
    emit handoverChanged();
}

// No box: only the UI's side of standby, so the flow can be tested on the PC.
bool FakeBackend::setStandby(bool standby)
{
    if (standby != m_standby) {
        qCInfo(lcBackend) << (standby ? "Box in standby (fake)" : "Box awake (fake)");
        m_standby = standby;
        emit standbyChanged();
    }
    return true;
}

// No box: the sleep timer only shows its end time (nothing goes to standby on the PC)
bool FakeBackend::setSleepTimer(int minutes)
{
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    m_sleepTimer = { { QStringLiteral("minutes"), minutes }, { QStringLiteral("endsAt"), minutes ? now + minutes * 60 : 0 },
                     { QStringLiteral("left"), minutes * 60 } };
    qCInfo(lcBackend) << "Sleep timer (fake):" << minutes << "min";
    emit sleepTimerChanged();
    return true;
}

// Box settings test data (hard cases: a long zone list, a long Enigma2 label, codes we have no name for)
QVariantMap FakeBackend::fakeBoxSettings(const QString &area)
{
    const auto list = [](std::initializer_list<std::pair<const char *, const char *>> items) {
        QVariantList out;
        for (const auto &i : items)
            out.append(QVariant(QVariantList { QString::fromUtf8(i.first), QString::fromUtf8(i.second) }));
        return out;
    };
    const QVariantList languages = list({ { "", "None" }, { "orj dos ory org", "Original" }, { "ara", "Arabic" },
        { "eng Englisch", "English" }, { "fra fre", "French" }, { "deu ger", "German" }, { "ita", "Italian" },
        { "tur Audio_TUR", "Turkish" }, { "fas per", "Persian" } });
    const bool africa = area == QLatin1String("Africa");
    QVariantList zones = africa ? list({ { "Algiers", "Algiers" }, { "Cairo", "Cairo" }, { "Casablanca", "Casablanca" }, { "Tunis", "Tunis" } })
                                : list({ { "Amsterdam", "Amsterdam" }, { "Berlin", "Berlin" }, { "Brussels", "Brussels" },
                                         { "Paris", "Paris" }, { "Kyiv", "Kyiv (Kiev, Ukraine, very long label for the layout)" } });
    const auto entry = [](const QString &value, const QVariantList &choices) {
        return QVariantMap { { QStringLiteral("value"), value }, { QStringLiteral("choices"), choices } };
    };
    return { { QStringLiteral("audioLanguage"), entry(QStringLiteral("orj dos ory org"), languages) },
             { QStringLiteral("subtitleLanguage"), entry(QString(), languages) },
             { QStringLiteral("timezoneArea"), entry(area, list({ { "Africa", "Africa" }, { "America", "America" },
                                                                  { "Asia", "Asia" }, { "Europe", "Europe" } })) },
             { QStringLiteral("timezone"), entry(africa ? QStringLiteral("Tunis") : QStringLiteral("Paris"), zones) } };
}

bool FakeBackend::setGuideSetting(bool on, const QString &time)
{
    m_guideSettings.insert(QStringLiteral("on"), on);
    m_guideSettings.insert(QStringLiteral("time"), time);
    QVariantMap epg = m_guideSettings.value(QStringLiteral("epgimport")).toMap();
    epg.insert(QStringLiteral("on"), on);
    epg.insert(QStringLiteral("time"), time);
    m_guideSettings.insert(QStringLiteral("epgimport"), epg);
    qCInfo(lcBackend) << "Programme guide (fake)" << (on ? "on" : "off") << "at" << time;
    emit guideSettingsChanged();
    return true;
}

bool FakeBackend::guideUpdateNow()
{
    QVariantMap epg = m_guideSettings.value(QStringLiteral("epgimport")).toMap();
    epg.insert(QStringLiteral("running"), true);
    m_guideSettings.insert(QStringLiteral("epgimport"), epg);
    QVariantMap iptv = m_guideSettings.value(QStringLiteral("iptv")).toMap();
    iptv.insert(QStringLiteral("busy"), true);
    iptv.insert(QStringLiteral("waiting"), true);
    m_guideSettings.insert(QStringLiteral("iptv"), iptv);
    qCInfo(lcBackend) << "Programme guide (fake): Update now";
    emit guideSettingsChanged();
    return true;
}

bool FakeBackend::setBoxSetting(const QString &key, const QString &value)
{
    if (!m_boxSettings.contains(key))
        return false;
    if (key == QLatin1String("timezoneArea")) {
        m_boxSettings = fakeBoxSettings(value);
    } else {
        QVariantMap entry = m_boxSettings.value(key).toMap();
        entry.insert(QStringLiteral("value"), value);
        m_boxSettings.insert(key, entry);
    }
    qCInfo(lcBackend) << "Box setting (fake)" << key << "->" << value;
    emit boxSettingsChanged();
    return true;
}

// No box to restart: only logged, so the flow can be looked at on the PC. Refused like the bridge does
// while the made-up update or store item is being installed.
bool FakeBackend::restartBox(const QString &what)
{
    const QString store = m_store.value(QStringLiteral("job")).toString();
    if (m_update.value(QStringLiteral("job")).toString() == QLatin1String("install")
        || store == QLatin1String("install") || store == QLatin1String("remove")) {
        qCInfo(lcBackend) << "Restart refused (fake): installing";
        QTimer::singleShot(0, this, [this] { emit restartFailed(QStringLiteral("installing")); });
        return true;
    }
    qCInfo(lcBackend) << "Restart asked (fake, nothing restarts):" << what;
    return true;
}

void FakeBackend::fakeTracks(const QString &ref, QVariantList *audio, QVariantList *subtitles) const
{
    struct Track { const char *language; const char *description; };
    // Channel 1 has the hard case (many tracks, special codes, a long description), then it varies.
    static const QList<QList<Track>> audioSets = {
        { { "eng", "Dolby Digital 5.1" }, { "deu", "Stereo" }, { "ara", "Stereo" }, { "qaa", "Original soundtrack" },
          { "qad", "Audio description for viewers with sight loss, narrated over the original stereo mix" },
          { "", "MP2" }, { "fra/eng", "AC3" } },
        { { "fra", "Stéréo" }, { "eng/deu", "Dolby Digital" } },
        { { "und", "MPEG-4 AAC" } },
        { { "ara", "" } },
    };
    static const QList<QList<Track>> subtitleSets = {
        { { "ara", "dvb" }, { "fra", "teletext" }, { "eng", "dvb" }, { "deu", "teletext" }, { "xyz", "srt" } },
        {},
        {},
        { { "eng", "dvb" } },
    };
    const int number = m_channels.value(ref).value(QStringLiteral("number")).toInt();
    const int set = qMax(0, number - 1) % audioSets.size();
    const int chosenAudio = m_audioChoice.value(ref, 0);
    const int chosenSub = m_subtitleChoice.value(ref, -1);
    for (int i = 0; i < audioSets.at(set).size(); ++i)
        audio->append(QVariantMap { { QStringLiteral("index"), i },
                                    { QStringLiteral("language"), QString::fromUtf8(audioSets.at(set).at(i).language) },
                                    { QStringLiteral("description"), QString::fromUtf8(audioSets.at(set).at(i).description) },
                                    { QStringLiteral("active"), i == chosenAudio } });
    for (int i = 0; i < subtitleSets.at(set).size(); ++i)
        subtitles->append(QVariantMap { { QStringLiteral("index"), i },
                                        { QStringLiteral("language"), QString::fromUtf8(subtitleSets.at(set).at(i).language) },
                                        { QStringLiteral("kind"), QString::fromUtf8(subtitleSets.at(set).at(i).description) },
                                        { QStringLiteral("active"), i == chosenSub } });
}

QVariantMap FakeBackend::tracks() const
{
    if (m_current.isEmpty() && m_iptv.playingInfo().isEmpty())
        return { { QStringLiteral("loaded"), true }, { QStringLiteral("available"), false } };
    QVariantList audio, subtitles;
    fakeTracks(m_current, &audio, &subtitles);
    return { { QStringLiteral("loaded"), true }, { QStringLiteral("available"), true },
             { QStringLiteral("audio"), audio }, { QStringLiteral("subtitles"), subtitles } };
}

bool FakeBackend::setAudioTrack(int index)
{
    QVariantList audio, subtitles;
    fakeTracks(m_current, &audio, &subtitles);
    if (index < 0 || index >= audio.size())
        return false;
    m_audioChoice.insert(m_current, index);
    qCInfo(lcBackend) << "Audio track" << index + 1 << "of" << audio.size();
    emit tracksChanged();
    return true;
}

bool FakeBackend::setSubtitle(int index)
{
    QVariantList audio, subtitles;
    fakeTracks(m_current, &audio, &subtitles);
    if (index < -1 || index >= subtitles.size())
        return false;
    m_subtitleChoice.insert(m_current, index);
    qCInfo(lcBackend) << (index < 0 ? "Subtitles off" : "Subtitle") << (index < 0 ? 0 : index + 1);
    emit tracksChanged();
    return true;
}

// Hard cases: a long model name, two disks, wired and Wi-Fi, no tuner information.
// Dish step test data, hard cases: a tuner with more satellites than the card shows and a long
// hardware name, a terrestrial tuner, and a satellite tuner that is not set up.
QVariantMap FakeBackend::tunerSetup() const
{
    auto sat = [](int pos, const QString &name) {
        return QVariantMap { { QStringLiteral("pos"), pos }, { QStringLiteral("name"), name } };
    };
    const QVariantList sats = { sat(192, QStringLiteral("Astra 1KR/1L/1M/1N (19.2E)")), sat(130, QStringLiteral("Hotbird 13B/13C/13G (13.0E)")),
                                sat(70, QStringLiteral("Eutelsat 7B/7C (7.0E)")), sat(-80, QStringLiteral("Eutelsat 8 West B (8.0W)")),
                                sat(260, QStringLiteral("Badr 4/5/6/7 (26.0E)")) };
    auto tuner = [](const QString &slot, const QString &name, const QString &kind, const QString &mode,
                    bool autoSat, const QVariantList &list) {
        return QVariantMap { { QStringLiteral("slot"), slot }, { QStringLiteral("name"), name },
                             { QStringLiteral("kind"), kind }, { QStringLiteral("mode"), mode },
                             { QStringLiteral("auto"), autoSat }, { QStringLiteral("sats"), list },
                             { QStringLiteral("satCount"), list.size() } };
    };
    return { { QStringLiteral("tuners"), QVariantList {
        tuner(QStringLiteral("A"), QStringLiteral("Vuplus DVB-S NIM(SI2166) (DVB-S2X) with a very long hardware description"),
              QStringLiteral("satellite"), QStringLiteral("advanced"), false, sats),
        tuner(QStringLiteral("B"), QStringLiteral("Vuplus DVB-T2 NIM(SI2169)"), QStringLiteral("terrestrial"), QString(), false, {}),
        tuner(QStringLiteral("C"), QStringLiteral("Vuplus DVB-S NIM(SI2166)"), QStringLiteral("satellite"), QStringLiteral("nothing"), false, {}),
    } } };
}

// Scan step test data: nothing found before the first (pretend) scan; after Exit from the
// stand-in screen a large count with thousands separators (hard case for the layout).
void FakeBackend::loadServiceCounts()
{
    const bool scanned = m_scanned;
    m_serviceCounts = { { QStringLiteral("tv"), scanned ? 12483 : 0 }, { QStringLiteral("radio"), scanned ? 1907 : 0 } };
    emit serviceCountsChanged();
}

// Signal step test data: tuner A on Astra 19.2E, locked, the numbers moving a little each second
void FakeBackend::loadTunerSignal()
{
    if (m_infobarScenario == QLatin1String("noSignal")) {
        m_tunerSignal = { { QStringLiteral("source"), QStringLiteral("tuner") },
                          { QStringLiteral("slot"), QStringLiteral("B") } };
        emit tunerSignalChanged();
        return;
    }
    static const int quality[] = { 86, 84, 87, 85, 88, 83 };
    static const double snr[] = { 13.1, 12.9, 13.3, 13.0, 13.4, 12.8 };
    const int i = m_signalTick++ % 6;
    const bool terrestrial = m_infobarScenario == QLatin1String("terrestrial");
    m_tunerSignal = { { QStringLiteral("source"), QStringLiteral("tuner") }, { QStringLiteral("slot"), terrestrial ? QStringLiteral("B") : QStringLiteral("A") },
                      { QStringLiteral("orbpos"), terrestrial ? QVariant() : QVariant(192) }, { QStringLiteral("locked"), true },
                      { QStringLiteral("quality"), quality[i] }, { QStringLiteral("snrDb"), snr[i] },
                      { QStringLiteral("tunerType"), terrestrial ? QStringLiteral("DVB-T") : QStringLiteral("DVB-S") },
                      { QStringLiteral("frequency"), terrestrial ? 474 : 11778 },
                      { QStringLiteral("pol"), terrestrial ? QString() : QStringLiteral("V") },
                      // bridge 0.49.0: satellite name, symbol rate, PIDs and frame rate
                      { QStringLiteral("satName"), terrestrial ? QVariant() : QVariant(QStringLiteral("Astra 1KR/1L/1M/1N")) },
                      { QStringLiteral("symbolRate"), terrestrial ? QVariant() : QVariant(27500) },
                      { QStringLiteral("vpid"), terrestrial ? 2010 : 1010 }, { QStringLiteral("apid"), terrestrial ? 2011 : 1021 },
                      { QStringLiteral("sid"), terrestrial ? 1025 : 8210 }, { QStringLiteral("fps"), terrestrial ? 50 : 25 } };
    emit tunerSignalChanged();
}

QVariantMap FakeBackend::boxInfo() const
{
    const auto disk = [](const char *mount, double totalGb, double freeGb) {
        return QVariantMap { { QStringLiteral("mount"), QString::fromUtf8(mount) },
                             { QStringLiteral("total"), qint64(totalGb * 1e9) }, { QStringLiteral("free"), qint64(freeGb * 1e9) } };
    };
    const auto net = [](const char *name, bool wifi, const char *ip, const char *mac, bool cable) {
        return QVariantMap { { QStringLiteral("name"), QString::fromUtf8(name) }, { QStringLiteral("wifi"), wifi },
                             { QStringLiteral("ip"), QString::fromUtf8(ip) }, { QStringLiteral("mac"), QString::fromUtf8(mac) },
                             { QStringLiteral("cable"), cable } };
    };
    const bool noCable = m_setupScenario.contains(QLatin1String("nocable"), Qt::CaseInsensitive);
    if (!m_boxInfoAsked)
        return {};   // "lateLink": never answered yet
    return {
        { QStringLiteral("displaybrand"), QStringLiteral("Test Brand") },
        { QStringLiteral("displaymodel"), QStringLiteral("Ultra Long Model Name 4K Combo Twin Edition") },
        { QStringLiteral("displaydistro"), QStringLiteral("OpenPLi") },
        { QStringLiteral("imgversion"), QStringLiteral("homebuild") },
        { QStringLiteral("imgrevision"), QStringLiteral("3256ee6f") },
        { QStringLiteral("compiledate"), QStringLiteral("20261103") },
        { QStringLiteral("kernel"), QStringLiteral("4.1.20-1.9") },
        { QStringLiteral("socfamily"), QStringLiteral("bcm72604") },
        { QStringLiteral("cores"), 2 },
        { QStringLiteral("memory"), QVariantMap { { QStringLiteral("total"), qint64(1354887168) }, { QStringLiteral("available"), qint64(1176752128) } } },
        { QStringLiteral("storage"), QVariantList { disk("/", 3.75, 3.36), disk("/media/hdd", 1000.2, 12.5) } },
        { QStringLiteral("network"), QVariantList { net("eth0", false, noCable ? "" : "192.0.2.10", "00:00:5e:00:53:01", !noCable), net("wlan0", true, "", "00:00:5e:00:53:02", false) } },
        { QStringLiteral("tuners"), QVariantList {} },
        { QStringLiteral("uptime"), 190481 },
        { QStringLiteral("multiboot"), true },
    };
}

void FakeBackend::setHealthScenario(const QString &scenario)
{
    m_healthScenario = scenario;
    m_healthTick = 0;
    m_healthProcessesSeen = false;
    m_boxHealth.clear();
    emit boxHealthChanged();
}

void FakeBackend::loadBoxHealth(bool withProcesses)
{
    ++m_healthRequests;
    if (withProcesses) ++m_healthProcessRequests;
    if (m_healthScenario == QLatin1String("noData")) {
        m_boxHealth.clear();
        emit boxHealthChanged();
        return;
    }
    const int t = m_healthTick++;
    const bool first = t == 0;
    const auto wave = [t](double base, double spread, double phase) {
        return base + spread * std::sin((t + phase) / 4.0) + spread * 0.4 * std::sin((t + phase) / 1.6);
    };
    const auto clamp = [](double v, double lo, double hi) { return std::max(lo, std::min(hi, v)); };
    const bool quiet = m_healthScenario == QLatin1String("quiet");   // like the Trio on IPTV: all cores under 15 %
    const double core0 = quiet ? clamp(wave(5, 2.5, 0), 1, 99) : clamp(wave(22, 12, 0), 1, 99);
    const double core1 = quiet ? clamp(wave(9, 3, 3), 1, 100)
                               : clamp(wave(88, 10, 3), 1, 100);   // Enigma2 keeps one core busy, as seen on the Zero 4K
    const auto disk = [](const char *mount, double totalGb, double freeGb) {
        return QVariantMap { { QStringLiteral("mount"), QString::fromUtf8(mount) },
                             { QStringLiteral("total"), qint64(totalGb * 1e9) }, { QStringLiteral("free"), qint64(freeGb * 1e9) } };
    };
    const bool hot = m_healthScenario == QLatin1String("hot");
    QVariantList temps;
    if (m_healthScenario != QLatin1String("noSensor"))
        temps.append(QVariantMap { { QStringLiteral("name"), QStringLiteral("cpu-thermal") },
                                   { QStringLiteral("c"), std::round(clamp(wave(hot ? 72 : 61, 3, 1), 40, 90) * 10) / 10 } });
    const double used = 340e6 + 20e6 * std::sin(t / 5.0);
    QVariantMap health {
        { QStringLiteral("cores"), first ? QVariant() : QVariantList { std::round(core0 * 10) / 10, std::round(core1 * 10) / 10 } },
        { QStringLiteral("cpu"), first ? QVariant() : QVariant(std::round((core0 + core1) * 5) / 10) },
        { QStringLiteral("temps"), temps },
        { QStringLiteral("memory"), QVariantMap { { QStringLiteral("total"), qint64(1354887168) },
                                                  { QStringLiteral("available"), qint64(1354887168 - used) },
                                                  { QStringLiteral("cached"), qint64(208850944) } } },
        { QStringLiteral("storage"), QVariantList { disk("/", 3.75, 3.27), disk("/media/usb", 29.8, 3.7) } },
        { QStringLiteral("network"), QVariantList { QVariantMap {
            { QStringLiteral("name"), QStringLiteral("eth0") }, { QStringLiteral("wifi"), false },
            { QStringLiteral("cable"), true }, { QStringLiteral("speed"), 100 },
            { QStringLiteral("rx"), first ? QVariant() : QVariant(qint64(clamp(wave(6.2e6, 1.4e6, 2), 2e5, 9e6))) },
            { QStringLiteral("tx"), first ? QVariant() : QVariant(qint64(clamp(wave(1.5e5, 6e4, 5), 1e4, 5e5))) } } } },
        { QStringLiteral("uptime"), 190481 + t },
    };
    if (m_healthScenario == QLatin1String("fan"))
        health.insert(QStringLiteral("fan"), int(clamp(wave(1450, 80, 2), 1100, 1900)));
    if (withProcesses) {
        if (!m_healthProcessesSeen) {
            m_healthProcessesSeen = true;
            health.insert(QStringLiteral("processes"), QVariant());   // like the bridge: measured from the second scan
        } else {
            const auto proc = [](const char *name, double cpu, int mem) {
                return QVariantMap { { QStringLiteral("name"), QString::fromUtf8(name) },
                                     { QStringLiteral("cpu"), std::round(cpu * 10) / 10 }, { QStringLiteral("memMB"), mem } };
            };
            QVariantList list { proc("enigma2", clamp(wave(48, 3, 0), 30, 60), 67), proc("exteplayer3", clamp(wave(4, 2, 1), 0.5, 9), 20),
                                proc("nonameos", (t % 7 < 2) ? 14.0 : 2.6, 62), proc("dvb_server", 0.4, 4),
                                proc("mediaserver-wor", 0.3, 118) };   // a long name cut to 15 letters, unknown to the app
            std::sort(list.begin(), list.end(), [](const QVariant &a, const QVariant &b) {
                return a.toMap().value(QStringLiteral("cpu")).toDouble() > b.toMap().value(QStringLiteral("cpu")).toDouble();
            });
            health.insert(QStringLiteral("processes"), list);
        }
    }   // like the bridge: without withProcesses the answer has no "processes" at all
    m_boxHealth = health;
    emit boxHealthChanged();
}

void FakeBackend::loadBoxInfo()
{
    if (!m_linkReady)
        return;   // like the bridge: asked before the link is ready = never answered
    m_boxInfoAsked = true;
    emit boxInfoChanged();
}

QVariantMap FakeBackend::avSettings() const
{
    const QStringList common { QStringLiteral("50Hz"), QStringLiteral("60Hz"), QStringLiteral("multi"), QStringLiteral("auto") };
    QVariantList modes;
    const bool only720 = m_setupScenario == QLatin1String("only720p");
    const bool known = only720 || m_setupScenario == QLatin1String("tvKnown");
    for (const char *m : { "720p", "1080p", "2160p", "2160p30", "1080i", "576p" }) {
        const QString name = QString::fromUtf8(m);
        if (only720 && name != QLatin1String("720p") && name != QLatin1String("576p"))
            continue;
        modes.append(QVariantMap { { QStringLiteral("mode"), name },
                                   { QStringLiteral("rates"), name == QLatin1String("576p") ? QStringList { QStringLiteral("50Hz") } : common },
                                   // hard case: one size the TV showed nothing for (screen without a list)
                                   { QStringLiteral("failed"), !known && name == QLatin1String("2160p") } });
    }
    const auto choice = [this](const char *key, const QStringList &choices) {
        return QVariantMap { { QStringLiteral("value"), m_avValues.value(QString::fromUtf8(key)) }, { QStringLiteral("choices"), choices } };
    };
    const qint64 left = m_previewMode.isEmpty() ? 0 : qMax<qint64>(0, m_previewUntil - QDateTime::currentSecsSinceEpoch());
    QVariant preview;
    if (!m_previewMode.isEmpty())
        preview = QVariantMap { { QStringLiteral("mode"), m_previewMode }, { QStringLiteral("rate"), m_previewRate } };
    return {
        { QStringLiteral("mode"), m_mode }, { QStringLiteral("rate"), m_rate }, { QStringLiteral("modes"), modes },
        { QStringLiteral("tvModes"), known ? QStringLiteral("known") : QStringLiteral("unknown") },
        { QStringLiteral("preview"), preview }, { QStringLiteral("pending"), left },
        { QStringLiteral("safeStart"), m_safeStart ? QVariant(QVariantMap { { QStringLiteral("savedMode"), QStringLiteral("2160p") },
                                                                           { QStringLiteral("savedRate"), QStringLiteral("50Hz") },
                                                                           { QStringLiteral("mode"), QStringLiteral("1080p") },
                                                                           { QStringLiteral("rate"), QStringLiteral("50Hz") } })
                                                   : QVariant() },
        { QStringLiteral("aspect"), choice("aspect", { QStringLiteral("4_3"), QStringLiteral("16_9"), QStringLiteral("16_10"), QStringLiteral("auto") }) },
        { QStringLiteral("policy_169"), choice("policy_169", { QStringLiteral("letterbox"), QStringLiteral("panscan"), QStringLiteral("scale") }) },
        { QStringLiteral("policy_43"), choice("policy_43", { QStringLiteral("pillarbox"), QStringLiteral("panscan"), QStringLiteral("scale"), QStringLiteral("nonlinear") }) },
        { QStringLiteral("downmix_ac3"), choice("downmix_ac3", { QStringLiteral("downmix"), QStringLiteral("passthrough") }) },
        { QStringLiteral("downmix_aac"), choice("downmix_aac", { QStringLiteral("downmix"), QStringLiteral("passthrough") }) },
    };
}

bool FakeBackend::previewVideoMode(const QString &mode, const QString &rate, bool remember)
{
    Q_UNUSED(remember)
    m_previewMode = mode;
    m_previewRate = rate;
    m_previewUntil = QDateTime::currentSecsSinceEpoch() + 15;
    // Like the bridge: back by itself after 15 s unless kept
    const qint64 until = m_previewUntil;
    QTimer::singleShot(15000, this, [this, until] {
        if (!m_previewMode.isEmpty() && m_previewUntil == until)
            revertVideoMode();
    });
    emit avChanged();
    return true;
}

void FakeBackend::keepVideoMode()
{
    if (m_previewMode.isEmpty())
        return;
    m_mode = m_previewMode;
    m_rate = m_previewRate;
    m_previewMode.clear();
    m_safeStart = false;
    emit avChanged();
}

void FakeBackend::revertVideoMode()
{
    m_previewMode.clear();
    emit avChanged();
}

bool FakeBackend::setAv(const QString &key, const QVariant &value)
{
    if (!m_avValues.contains(key))
        return false;
    m_avValues.insert(key, value);
    emit avChanged();
    return true;
}

void FakeBackend::changeVolume(int step)
{
    m_muted = false;   // like the box: changing the volume ends mute
    m_volume = qBound(0, m_volume + (step > 0 ? 5 : -5), 100);
    emit volumeChanged();
    emit volumeShown();
}

void FakeBackend::toggleMute()
{
    m_muted = !m_muted;
    emit volumeChanged();
    emit volumeShown();
}

// --- Software update, practice with fake data (nothing is downloaded, installed or restarted) ------

namespace {
const QString kUiPkg = QStringLiteral("nonameos-ui");
const QString kBridgePkg = QStringLiteral("enigma2-plugin-extensions-nonameosbridge");
const QString kBrandingPkg = QStringLiteral("nonameos-branding");
const QString kConnectorPkg = QStringLiteral("qt6-eglfs-broadcom");
const int kFakeStageMs = 700;

bool blocksChecking(const QString &scenario)
{
    return scenario == QLatin1String("unsigned") || scenario == QLatin1String("noFeed") || scenario == QLatin1String("clock");
}
}

void FakeBackend::setUpdateScenario(const QString &scenario)
{
    m_updateScenario = scenario;
    m_fakeInstalled.clear();
    m_update.clear();
    loadSoftwareUpdate();
}

void FakeBackend::loadSoftwareUpdate()
{
    if (m_fakeInstalled.isEmpty())
        m_fakeInstalled = { { kUiPkg, QStringLiteral("0.1.2-r39") }, { kBridgePkg, QStringLiteral("0.18.0-r0") },
                            { kBrandingPkg, QStringLiteral("0.1.0-r0") }, { kConnectorPkg, QStringLiteral("0.1.5-r0") } };
    const bool blocked = blocksChecking(m_updateScenario);
    const QVariant result = blocked ? QVariant() : m_update.value(QStringLiteral("result"));
    const QString job = m_update.value(QStringLiteral("job")).toString();
    m_update = { { QStringLiteral("canCheck"), !blocked }, { QStringLiteral("reason"), blocked ? m_updateScenario : QString() },
                 { QStringLiteral("installed"), m_fakeInstalled }, { QStringLiteral("job"), job },
                 { QStringLiteral("stage"), m_update.value(QStringLiteral("stage")) }, { QStringLiteral("result"), result },
                 { QStringLiteral("practice"), true }, { QStringLiteral("testMode"), false },
                 { QStringLiteral("early"), m_fakeEarly },
                 // the OpenPLi base line; the Enigma2 version is left out to show "unknown"
                 { QStringLiteral("base"), QVariantMap { { QStringLiteral("distro"), QStringLiteral("OpenPLi") },
                                                         { QStringLiteral("revision"), QStringLiteral("3256ee6f") },
                                                         { QStringLiteral("built"), QStringLiteral("20261129") },
                                                         { QStringLiteral("enigma2"), QString() } } } };
    emit softwareUpdateChanged();
}

bool FakeBackend::checkForUpdates()
{
    fakeUpdateJob(QStringLiteral("check"));
    return true;
}

bool FakeBackend::installUpdates()
{
    fakeUpdateJob(QStringLiteral("install"));
    return true;
}

bool FakeBackend::setEarlyUpdates(bool on)
{
    if (m_update.isEmpty())
        loadSoftwareUpdate();
    if (!m_update.value(QStringLiteral("job")).toString().isEmpty()) {
        emit softwareUpdateRefused(QStringLiteral("busy"));
        return true;
    }
    qCInfo(lcBackend) << "Software update (practice, fake data): early updates" << (on ? "on" : "off");
    m_fakeEarly = on;
    m_update.insert(QStringLiteral("result"), QVariant());   // the last result came from the other folder
    loadSoftwareUpdate();
    return true;
}

void FakeBackend::fakeUpdateJob(const QString &kind)
{
    if (m_update.isEmpty())
        loadSoftwareUpdate();
    if (!m_update.value(QStringLiteral("canCheck")).toBool()) {
        emit softwareUpdateRefused(m_update.value(QStringLiteral("reason")).toString());
        return;
    }
    if (!m_update.value(QStringLiteral("job")).toString().isEmpty()) {
        emit softwareUpdateRefused(QStringLiteral("busy"));
        return;
    }
    qCInfo(lcBackend) << "Software update (practice, fake data):" << kind << "- scenario" << m_updateScenario;
    const QStringList stages = kind == QLatin1String("check")
        ? QStringList { QStringLiteral("connect"), QStringLiteral("list") }
        : QStringList { QStringLiteral("connect"), QStringLiteral("list"), QStringLiteral("trial"), QStringLiteral("install") };
    m_update.insert(QStringLiteral("job"), kind);
    m_update.insert(QStringLiteral("result"), QVariant());
    for (int i = 0; i < stages.size(); ++i) {
        QTimer::singleShot(i * kFakeStageMs, this, [this, stage = stages.at(i)] {
            m_update.insert(QStringLiteral("stage"), stage);
            emit softwareUpdateChanged();
        });
    }
    QTimer::singleShot(int(stages.size()) * kFakeStageMs, this, [this, kind] {
        const QString s = m_updateScenario;
        QVariantMap result { { QStringLiteral("kind"), kind }, { QStringLiteral("time"), QDateTime::currentSecsSinceEpoch() } };
        QVariantList updates;
        if (s == QLatin1String("updates") || s == QLatin1String("uiOnly")) {
            updates.append(QVariantMap { { QStringLiteral("name"), kUiPkg },
                                         { QStringLiteral("installed"), m_fakeInstalled.value(kUiPkg) },
                                         { QStringLiteral("available"), QStringLiteral("0.1.2-r40") } });
            if (s == QLatin1String("updates"))
                updates.append(QVariantMap { { QStringLiteral("name"), kBridgePkg },
                                             { QStringLiteral("installed"), m_fakeInstalled.value(kBridgePkg) },
                                             { QStringLiteral("available"), QStringLiteral("0.19.0-r0") } });
        }
        if (s == QLatin1String("base")) {   // Enigma2 parts rebuilt at newer pinned commits (base: true)
            updates.append(QVariantMap { { QStringLiteral("name"), QStringLiteral("enigma2-plugin-extensions-openwebif") },
                                         { QStringLiteral("installed"), QStringLiteral("2.4.1-git389+56bf7840") },
                                         { QStringLiteral("available"), QStringLiteral("2.4.1-git392+49d09590") },
                                         { QStringLiteral("base"), true } });
            updates.append(QVariantMap { { QStringLiteral("name"), QStringLiteral("enigma2") },
                                         { QStringLiteral("installed"), QStringLiteral("3.12+git22246+91d32b50") },
                                         { QStringLiteral("available"), QStringLiteral("3.12+git22301+a1b2c3d4") },
                                         { QStringLiteral("base"), true } });
        }
        const bool fails = s != QLatin1String("updates") && s != QLatin1String("uiOnly") && s != QLatin1String("upToDate")
            && s != QLatin1String("base");
        if (fails) {
            result.insert(QStringLiteral("ok"), false);
            result.insert(QStringLiteral("error"), s);
        } else if (kind == QLatin1String("check")) {
            result.insert(QStringLiteral("ok"), true);
            result.insert(QStringLiteral("updates"), updates);
        } else {
            QStringList changed;
            bool base = false;
            for (const QVariant &u : updates) {
                const QVariantMap m = u.toMap();
                if (m.value(QStringLiteral("base")).toBool())
                    base = true;   // the bridge lists only its own packages as installed
                else
                    m_fakeInstalled.insert(m.value(QStringLiteral("name")).toString(), m.value(QStringLiteral("available")));
                changed << m.value(QStringLiteral("name")).toString();
            }
            result.insert(QStringLiteral("ok"), true);
            result.insert(QStringLiteral("updates"), updates);
            result.insert(QStringLiteral("changed"), changed);
            result.insert(QStringLiteral("restart"), (base || changed.contains(kBridgePkg)) ? QStringLiteral("enigma2")
                                                     : changed.isEmpty() ? QString() : QStringLiteral("ui"));
            m_updateScenario = QStringLiteral("upToDate");   // the next check finds nothing new
        }
        m_update.insert(QStringLiteral("installed"), m_fakeInstalled);
        m_update.insert(QStringLiteral("job"), QString());
        m_update.insert(QStringLiteral("stage"), QString());
        m_update.insert(QStringLiteral("result"), result);
        qCInfo(lcBackend) << "Software update (practice):" << kind << (fails ? "failed: " + s : QStringLiteral("done"));
        emit softwareUpdateChanged();
    });
    emit softwareUpdateChanged();
}

bool FakeBackend::restartAfterUpdate()
{
    // Practice: nothing restarts. The screen says so (practice) and goes back to its normal state.
    qCInfo(lcBackend) << "Software update (practice): restart skipped, fake data";
    m_update.insert(QStringLiteral("result"), QVariant());
    emit softwareUpdateChanged();
    return true;
}

void FakeBackend::setIptvScenario(const QString &scenario)
{
    m_iptv.notOwner = scenario == QLatin1String("notOwner");
    m_iptv.noPlay = scenario == QLatin1String("noPlay");
    if (m_iptv.noAccounts != (scenario == QLatin1String("noAccounts"))) {
        m_iptv.noAccounts = scenario == QLatin1String("noAccounts");
        iptvReset();
    }
    if (scenario == QLatin1String("clearMarks")) {
        m_iptv.clearMarks();
        iptvReset();
    }
    // The box refused account 1's provider certificate (EPG and picons shows the switch row); any other
    // scenario takes that result away again
    if (scenario == QLatin1String("certRefused"))
        iptvRefreshEvent({ { QStringLiteral("job"), QVariant() }, { QStringLiteral("stage"), QString() },
                           { QStringLiteral("result"), QVariantMap { { QStringLiteral("account"), 1 }, { QStringLiteral("ok"), false },
                                                                     { QStringLiteral("error"), QStringLiteral("certificate refused") } } } });
    else if (iptvRefresh().value(QStringLiteral("result")).toMap().value(QStringLiteral("error")) == QLatin1String("certificate refused"))
        iptvRefreshEvent({ { QStringLiteral("job"), QVariant() }, { QStringLiteral("stage"), QString() } });
    if (scenario == QLatin1String("streamEnds")) {
        const QVariantMap playing = m_iptv.playingInfo();
        m_iptv.stopPlaying();
        if (!playing.isEmpty())
            QTimer::singleShot(60, this, [this, playing] {
                iptvEndedEvent(playing.value(QStringLiteral("account")).toInt(), playing.value(QStringLiteral("key")).toString());
            });
    }
    // The channel playing is starting / reconnecting / really playing again (bridge 0.67's "iptvPhase")
    if (scenario == QLatin1String("streamStarting") || scenario == QLatin1String("streamReconnecting")
        || scenario == QLatin1String("streamPlaying")) {
        const QVariantMap playing = m_iptv.playingInfo();
        const QString phase = scenario == QLatin1String("streamStarting") ? QStringLiteral("starting")
            : scenario == QLatin1String("streamReconnecting") ? QStringLiteral("reconnecting") : QString();
        if (!playing.isEmpty())
            iptvPhaseEvent(playing.value(QStringLiteral("account")).toInt(), playing.value(QStringLiteral("key")).toString(), phase);
    }
    // A box without a dish: the satellite Favourites bouquet is empty (Home's one Favourites row)
    const bool noSat = scenario == QLatin1String("noSatFavourites");
    if (noSat && m_savedFavourites.isEmpty()) {
        m_savedFavourites = m_bouquetRefs.value(QStringLiteral("fav"));
        m_bouquetRefs.insert(QStringLiteral("fav"), QStringList());
        notifyDataChanged();
    } else if (!noSat && !m_savedFavourites.isEmpty()) {
        m_bouquetRefs.insert(QStringLiteral("fav"), m_savedFavourites);
        m_savedFavourites.clear();
        notifyDataChanged();
    }
    if (scenario == QLatin1String("nothingPlays")) {   // after a reboot with no last channel (Home, bug 8)
        m_iptv.stopPlaying();
        iptvSatelliteZap();
        m_current.clear();
        emit tracksChanged();
        emit currentChanged();
    }
    if (scenario == QLatin1String("uiRestart")) {
        const QVariantMap playing = m_iptv.playingInfo();
        iptvReset();
        QTimer::singleShot(60, this, [this, playing] { iptvPlayingFromBox(playing); });
    }
}

bool FakeBackend::applySecurity(const QString &password, bool webLogin, bool ssh, bool telnetFtp)
{
    const bool all = m_setupScenario == QLatin1String("switchesFail");
    if (!all && m_setupScenario != QLatin1String("telnetStaysOn"))
        return Backend::applySecurity(password, webLogin, ssh, telnetFtp);
    QTimer::singleShot(300, this, [this, all] {
        emit securityApplied(false, false, all ? QStringLiteral("not switched: webLogin ssh telnetFtp") : QStringLiteral("not switched: telnetFtp"));
    });
    return true;
}

QVariantMap FakeBackend::security() const
{
    QVariantMap status = Backend::security();
    status.insert(QStringLiteral("telnetFtp"), m_telnetFtp);
    return status;
}

// Settings -> Network -> Telnet and FTP: "telnetStaysOn" (setup scenario) fails like a server that did not follow
bool FakeBackend::setTelnetFtp(bool on)
{
    const bool stuck = m_setupScenario == QLatin1String("telnetStaysOn");
    const bool noPassword = m_setupScenario == QLatin1String("noPassword");
    qCInfo(lcBackend) << "Telnet and FTP (fake):" << (on ? "on" : "off");
    QTimer::singleShot(300, this, [this, on, stuck, noPassword] {
        if (!stuck && !noPassword)
            m_telnetFtp = on;
        emit securityApplied(!stuck && !noPassword, false,
                             stuck ? QStringLiteral("not switched: telnetFtp") : noPassword ? QStringLiteral("password needed") : QString());
        emit securityChanged();
    });
    return true;
}

void FakeBackend::setSetupScenario(const QString &scenario)
{
    if (scenario == QLatin1String("noAnswer")) {
        revertVideoMode();   // the box's 15 s ran out: back to what it had, the scenario stays
        return;
    }
    m_setupScenario = scenario;
    const bool late = scenario.startsWith(QLatin1String("lateLink"));
    const int generation = ++m_linkGeneration;
    if (late || !m_linkReady) {
        m_linkReady = !late;
        m_boxInfoAsked = !late;
        emit connectedChanged();
    }
    if (late) {
        QTimer::singleShot(1000, this, [this, generation] {
            if (generation != m_linkGeneration)
                return;
            m_linkReady = true;
            emit connectedChanged();
        });
    }
    m_previewMode.clear();
    m_mode = scenario.isEmpty() ? QStringLiteral("1080p") : QStringLiteral("720p");   // Enigma2's factory default
    m_rate = QStringLiteral("50Hz");
    emit avChanged();
    emit boxInfoChanged();
}

// Pretend box: the answer comes a moment later (never inside the call, like a real connection)
bool FakeBackend::iptvCall(const QString &type, const QVariantMap &params, const IptvReply &done)
{
    QTimer::singleShot(60, this, [this, type, params, done] {
        const QVariantMap reply = m_iptv.handle(type, params);
        done(reply);
        if (type == QLatin1String("iptvRefresh") && reply.value(QStringLiteral("started")).toBool()) {
            iptvRefreshEvent(m_iptv.status());
            m_iptvSteps.start();
        }
    });
    return true;
}

// ---- My apps: made-up plugins ----
namespace {
// A plain icon drawn here (our own shapes and letters), as PNG or JPEG bytes like a plugin's file
QByteArray fakeIcon(int width, int height, const QColor &plate, const QString &label, const char *format = "PNG")
{
    QImage image(width, height, QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::transparent);
    QPainter painter(&image);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.setPen(Qt::NoPen);
    painter.setBrush(plate);
    painter.drawRoundedRect(QRectF(0, 0, width, height), height * 0.18, height * 0.18);
    if (!label.isEmpty()) {
        QFont font = painter.font();
        font.setBold(true);
        font.setPixelSize(qMax(8, int(height * 0.5)));
        painter.setFont(font);
        painter.setPen(QColor(0xf2, 0xb1, 0x3d));
        painter.drawText(QRectF(0, 0, width, height), Qt::AlignCenter, label);
    }
    painter.end();
    QByteArray bytes;
    QBuffer buffer(&bytes);
    buffer.open(QIODevice::WriteOnly);
    image.save(&buffer, format);
    return bytes;
}

QString fakeId(const QString &name)
{
    return QString::fromLatin1(QCryptographicHash::hash(name.toUtf8(), QCryptographicHash::Sha1).toHex().left(16));
}
}

QVariantList FakeBackend::fakePlugins() const
{
    if (m_pluginScenario == QLatin1String("none"))
        return {};
    const QColor plate(0x22, 0x40, 0x5a);
    // { name, description, icon bytes ("" = the plugin has none) }
    struct Fake { QString name; QString description; QByteArray icon; };
    QList<Fake> list = {
        { QStringLiteral("EPG Import"), QStringLiteral("Imports XMLTV guide data"), fakeIcon(100, 40, plate, QStringLiteral("EPG")) },
        { QStringLiteral("Media scanner"), QStringLiteral("Finds media on USB and network drives"), fakeIcon(100, 40, plate, QStringLiteral("MEDIA")) },
        { QStringLiteral("AutoBackup"), QStringLiteral("Backs up your settings every night"), {} },
        { QStringLiteral("OpenWebif settings"), QStringLiteral("Web interface options"), fakeIcon(64, 64, QColor(0x2a, 0x6a, 0x5e), QStringLiteral("W")) },
        { QStringLiteral("Satellite Equipment Control: advanced positioner and DiSEqC motor setup with every option"),
          QStringLiteral("A very long name on purpose"), {} },
        { QString::fromUtf8("مدير الإضافات والتحديثات التلقائية لجهاز الاستقبال الرقمي"), QString::fromUtf8("اسم عربي طويل"),
          fakeIcon(100, 40, plate, QStringLiteral("AR")) },
        { QStringLiteral("Broken icon"), QStringLiteral("Its icon file is not a picture"), QByteArray("not a picture at all, just text") },
        { QStringLiteral("Tiny icon"), QStringLiteral("A 16 x 16 icon: the name shows instead"), fakeIcon(16, 16, plate, QString()) },
        { QStringLiteral("Huge icon"), QStringLiteral("A 1100 x 1100 icon: refused, the name shows instead"), fakeIcon(1100, 1100, plate, QStringLiteral("H")) },
        { QStringLiteral("CutListEditor"), QStringLiteral("Cuts recordings"), fakeIcon(220, 80, QColor(0x6a, 0x3d, 0x6e), QStringLiteral("CUT")) },
        { QStringLiteral("PicturePlayer"), QStringLiteral("Shows your photos"), fakeIcon(100, 40, QColor(0x7a, 0x4a, 0x26), QStringLiteral("JPG"), "JPEG") },
        { QStringLiteral("AudioSync"), QStringLiteral("Moves the sound to match the picture"), {} },
        { QStringLiteral("RemoteControlCode"), QStringLiteral("Changes the remote's code: not on Home at first"), {} },
        // A full tile and no logo-only picture in the pack; then one with everything
        { QStringLiteral("Dream Explorer"), QStringLiteral("Files on the box"), fakeIcon(100, 40, QColor(0x3a, 0x5a, 0x80), QStringLiteral("DE")) },
        { QStringLiteral("OpenWebif"), QStringLiteral("Web interface"), {} },
    };
    if (m_pluginScenario == QLatin1String("many")) {
        for (int i = int(list.size()) + 1; i <= 40; ++i)
            list.append({ QStringLiteral("Test plugin %1").arg(i), QString(),
                          i % 3 == 0 ? QByteArray() : fakeIcon(100, 40, plate, QString::number(i)) });
    }
    QVariantList plugins;
    for (const Fake &fake : list) {
        const QString id = fakeId(fake.name);
        const QString icon = fake.icon.isEmpty() ? QString() : AppIconImages::instance()->addData(id, fake.icon);
        QVariantMap plugin{ { QStringLiteral("id"), id }, { QStringLiteral("name"), fake.name },
                                    { QStringLiteral("description"), fake.description }, { QStringLiteral("icon"), icon },
                                    { QStringLiteral("tint"), icon.isEmpty() ? QString() : AppIconImages::instance()->tint(id) },
                                    { QStringLiteral("hideFirst"), fake.name == QLatin1String("RemoteControlCode") } };
        // The folder a real box would name: known to the tile pack for some, unknown for the others
        plugin.insert(tileFor(id, fake.name.toLower().remove(QLatin1Char(' ')), {}));
        plugins.append(plugin);
    }
    return plugins;
}

void FakeBackend::loadPlugins()
{
    // A moment later, like a box's answer
    QTimer::singleShot(200, this, [this] {
        const QVariantList list = fakePlugins();
        qCInfo(lcBackend) << "Plugins (fake):" << list.size();
        setPlugins(list, true);
    });
}

void FakeBackend::setPluginScenario(const QString &scenario)
{
    m_pluginScenario = scenario;
    setPlugins(fakePlugins(), true);
}

bool FakeBackend::openPlugin(const QString &id)
{
    const QString name = pluginName(id);
    if (name.isEmpty()) {
        qCWarning(lcBackend) << "Plugin refused: not in the list";
        emit handoverFailed(QString(), QStringLiteral("unknown plugin"));
        return true;
    }
    if (!m_handover.isEmpty()) {
        emit handoverFailed(name, QStringLiteral("busy"));
        return true;
    }
    qCInfo(lcBackend) << "Opening plugin (fake)" << name;
    return handover(name);
}

void FakeBackend::rescueHandover()
{
    if (m_handover.isEmpty())
        return;
    qCInfo(lcBackend) << "Rescue (fake)" << (m_pluginScenario == QLatin1String("stuck") ? "- a screen stays open" : "");
    endHandover();
    if (m_pluginScenario == QLatin1String("stuck"))
        emit handoverStuck();
}

// ---- Store on the PC (fake): ui/styles is the feed, the Styles folder is "installed" ----

namespace {
QString fakeInstalledDir(const QString &id)
{
    return Styles::defaultFolder(false) + QStringLiteral("/infobar/") + id;
}
}

namespace {
// A store picture drawn here when build/store-art has none (tours without running store_art.py)
QByteArray fakeArt(const QString &name, const QSize &size, const QColor &base, const QColor &accent)
{
    QImage image(size, QImage::Format_RGB32);
    QPainter p(&image);
    QLinearGradient g(0, 0, 0, size.height());
    g.setColorAt(0, base.lighter(135));
    g.setColorAt(1, base.darker(135));
    p.fillRect(image.rect(), g);
    p.fillRect(QRect(0, size.height() - 8, size.width(), 8), accent);
    QFont font(QStringLiteral("Readex Pro"));
    font.setPixelSize(size.height() / 4);
    font.setWeight(QFont::DemiBold);
    p.setFont(font);
    p.setPen(Qt::white);
    p.drawText(image.rect().adjusted(24, 0, -24, 0), Qt::AlignCenter, name);
    p.end();
    QByteArray bytes;
    QBuffer buffer(&bytes);
    buffer.open(QIODevice::WriteOnly);
    image.save(&buffer, "PNG");
    return bytes;
}

QString fakeArtUrl(const QString &id, const QString &which, const QString &name, const QColor &base, const QColor &accent)
{
    const QString file = QStringLiteral(NONAMEOS_SOURCE_STYLES "/../../build/store-art/") + id + QLatin1Char('/') + which + QStringLiteral(".png");
    if (QFileInfo::exists(file))
        return StoreImages::instance()->addFile(id, which, file, QStringLiteral("1"));
    return StoreImages::instance()->addData(id, which, fakeArt(name, which == QLatin1String("tile") ? QSize(480, 300) : QSize(1280, 250), base, accent),
                                            QStringLiteral("1"));
}

QVariantMap fakeTexts(const QString &en, const QString &fr, const QString &ar)
{
    return { { QStringLiteral("en"), en }, { QStringLiteral("fr"), fr }, { QStringLiteral("ar"), ar } };
}
}

QVariantList FakeBackend::fakeCatalog() const
{
    QVariantList items;
    const QString feed = QStringLiteral(NONAMEOS_SOURCE_STYLES "/infobar");
    for (const QString &id : QDir(feed).entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name)) {
        QFile file(feed + QLatin1Char('/') + id + QStringLiteral("/manifest.json"));
        if (!Styles::validId(id) || !file.open(QIODevice::ReadOnly))
            continue;
        const QJsonObject m = QJsonDocument::fromJson(file.readAll()).object();
        const QJsonObject tile = m.value(QStringLiteral("tile")).toObject();
        const QColor base(tile.value(QStringLiteral("background")).toString(QStringLiteral("#18232d")));
        const QColor accent(tile.value(QStringLiteral("accent")).toString(QStringLiteral("#2f7fd6")));
        const QString name = m.value(QStringLiteral("name")).toObject().value(QStringLiteral("en")).toString();
        items << QVariantMap{ { QStringLiteral("kind"), QStringLiteral("infobar") }, { QStringLiteral("id"), id },
                              { QStringLiteral("package"), QStringLiteral("nonameos-infobar-") + id },
                              { QStringLiteral("version"), m.value(QStringLiteral("version")).toString() },
                              { QStringLiteral("name"), m.value(QStringLiteral("name")).toObject().toVariantMap() },
                              { QStringLiteral("description"), m.value(QStringLiteral("description")).toObject().toVariantMap() },
                              { QStringLiteral("author"), m.value(QStringLiteral("author")).toString() },
                              { QStringLiteral("licence"), m.value(QStringLiteral("licence")).toString() },
                              { QStringLiteral("size"), 1258291 },
                              { QStringLiteral("languages"), QStringList{ QStringLiteral("en"), QStringLiteral("fr"), QStringLiteral("ar") } },
                              // as the bridge passes it on (checked there; the PC trusts our own source folder)
                              { QStringLiteral("banner"), m.contains(QStringLiteral("banner")) ? QVariant(m.value(QStringLiteral("banner")).toObject().toVariantMap()) : QVariant() },
                              { QStringLiteral("tileUrl"), fakeArtUrl(id, QStringLiteral("tile"), name, base, accent) },
                              { QStringLiteral("previewUrl"), m_fakePreviews.contains(id) ? fakeArtUrl(id, QStringLiteral("preview"), name, base, accent) : QString() } };
    }
    // Hard case: very long names, no pictures, not in the "feed" (a download is refused: notInFeed)
    items << QVariantMap{ { QStringLiteral("kind"), QStringLiteral("infobar") }, { QStringLiteral("id"), QStringLiteral("long-names") },
                          { QStringLiteral("package"), QStringLiteral("nonameos-infobar-long-names") }, { QStringLiteral("version"), QStringLiteral("2.10.3") },
                          { QStringLiteral("name"), fakeTexts(QStringLiteral("Extraordinarily Long Infobar Style Name For Testing"),
                                                              QStringLiteral("Nom de style de barre d’infos extraordinairement long"),
                                                              QStringLiteral("اسم نمط شريط معلومات طويل جدًا للاختبار والتجربة")) },
                          { QStringLiteral("description"), fakeTexts(QStringLiteral("A made-up style with a very long name and a long description that has to wrap on the details page without hiding the buttons."),
                                                                     QStringLiteral("Un style inventé avec un nom très long et une longue description qui doit passer à la ligne sur la page de détails."),
                                                                     QStringLiteral("نمط تجريبي باسم طويل جدًا ووصف طويل يجب أن يلتف في صفحة التفاصيل دون أن يخفي الأزرار.")) },
                          { QStringLiteral("author"), QStringLiteral("A Very Long Author Name Studio") }, { QStringLiteral("licence"), QStringLiteral("CC BY 4.0") },
                          { QStringLiteral("size"), 412000 }, { QStringLiteral("languages"), QStringList{ QStringLiteral("en"), QStringLiteral("ar") } },
                          { QStringLiteral("tileUrl"), QString() }, { QStringLiteral("previewUrl"), QString() } };
    return items;
}

// The catalog part of the store state for the scenario in use
void FakeBackend::fakeCatalogState()
{
    const QString s = m_storeScenario;
    const bool none = s == QLatin1String("offlineNoSaved") || s == QLatin1String("server");
    const QString error = s.isEmpty() ? QString()
                        : s == QLatin1String("offline") || s == QLatin1String("offlineNoSaved") ? QStringLiteral("unreachable")
                        : s == QLatin1String("badSignature") ? QStringLiteral("notGenuine") : s;
    m_store[QStringLiteral("catalog")] = none ? QVariantList() : fakeCatalog();
    m_store[QStringLiteral("catalogFrom")] = none ? QStringLiteral("none") : error.isEmpty() ? QStringLiteral("live") : QStringLiteral("saved");
    m_store[QStringLiteral("catalogError")] = error;
    m_store[QStringLiteral("catalogTime")] = none ? 0 : 1796300000;   // 3 Dec 2026
}

void FakeBackend::setStoreScenario(const QString &scenario, bool apply)
{
    m_storeScenario = scenario;
    if (!apply)
        return;
    loadStore();
    fakeCatalogState();
    emit storeChanged();
}

bool FakeBackend::storePreview(const QString &id)
{
    loadStore();
    if (!m_store.value(QStringLiteral("job")).toString().isEmpty()) {
        emit storeRefused(QStringLiteral("busy"));
        return true;
    }
    m_store[QStringLiteral("job")] = QStringLiteral("preview");
    m_store[QStringLiteral("target")] = id;
    emit storeChanged();
    QTimer::singleShot(kFakeStageMs, this, [this, id] {
        const bool offline = !m_storeScenario.isEmpty();
        if (!offline && id != QLatin1String("long-names") && !m_fakePreviews.contains(id))
            m_fakePreviews << id;
        fakeCatalogState();
        m_store[QStringLiteral("job")] = QString();
        m_store[QStringLiteral("result")] = QVariantMap{ { QStringLiteral("kind"), QStringLiteral("preview") }, { QStringLiteral("id"), id },
                                                         { QStringLiteral("ok"), !offline }, { QStringLiteral("error"), offline ? QStringLiteral("unreachable") : QString() } };
        emit storeChanged();
    });
    return true;
}

QVariantList FakeBackend::fakeStoreStyles() const
{
    QVariantList styles;
    const QString feed = QStringLiteral(NONAMEOS_SOURCE_STYLES "/infobar");
    for (const QString &id : QDir(feed).entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name)) {
        QFile file(feed + QLatin1Char('/') + id + QStringLiteral("/manifest.json"));
        if (!Styles::validId(id) || !file.open(QIODevice::ReadOnly))
            continue;
        const QJsonObject m = QJsonDocument::fromJson(file.readAll()).object();
        const QString name = m.value(QStringLiteral("name")).toObject().value(QStringLiteral("en")).toString();
        const bool installed = QFileInfo::exists(fakeInstalledDir(id) + QStringLiteral("/manifest.json"));
        styles << QVariantMap{ { QStringLiteral("kind"), QStringLiteral("infobar") }, { QStringLiteral("id"), id },
                               { QStringLiteral("package"), QStringLiteral("nonameos-infobar-") + id },
                               { QStringLiteral("version"), m.value(QStringLiteral("version")).toString() },
                               { QStringLiteral("name"), name }, { QStringLiteral("description"), name },
                               { QStringLiteral("installed"), installed ? m.value(QStringLiteral("version")).toString() : QString() } };
    }
    return styles;
}

void FakeBackend::loadStore()
{
    if (m_store.isEmpty())
        m_store = { { QStringLiteral("job"), QString() }, { QStringLiteral("stage"), QString() },
                    { QStringLiteral("styles"), QVariantList() }, { QStringLiteral("result"), QVariant() },
                    { QStringLiteral("catalog"), QVariantList() }, { QStringLiteral("catalogFrom"), QStringLiteral("none") },
                    { QStringLiteral("catalogError"), QString() }, { QStringLiteral("catalogTime"), 0 } };
    emit storeChanged();
}

void FakeBackend::fakeStoreJob(const QString &kind, const QString &id)
{
    loadStore();
    m_store[QStringLiteral("job")] = kind;
    m_store[QStringLiteral("stage")] = QStringLiteral("start");
    m_store[QStringLiteral("result")] = QVariant();
    emit storeChanged();
    QTimer::singleShot(kFakeStageMs, this, [this, kind, id] {
        QVariantMap result{ { QStringLiteral("kind"), kind }, { QStringLiteral("id"), id }, { QStringLiteral("ok"), true },
                            { QStringLiteral("error"), QString() } };
        if (qEnvironmentVariable("NONAMEOS_FAKE_STORE") == QLatin1String("fail")) {
            result[QStringLiteral("ok")] = false;
            result[QStringLiteral("error")] = QStringLiteral("noNetwork");
        } else if (!m_storeScenario.isEmpty() && kind != QLatin1String("remove")) {
            result[QStringLiteral("ok")] = false;   // the pretend store cannot be reached (or failed its check)
            result[QStringLiteral("error")] = m_storeScenario == QLatin1String("badSignature") ? QStringLiteral("notGenuine")
                                            : m_storeScenario.startsWith(QLatin1String("offline")) ? QStringLiteral("unreachable") : m_storeScenario;
        } else if (kind == QLatin1String("install") && id == QLatin1String("long-names")) {
            result[QStringLiteral("ok")] = false;
            result[QStringLiteral("error")] = QStringLiteral("notInFeed");
        } else if (kind == QLatin1String("install")) {
            const QString from = QStringLiteral(NONAMEOS_SOURCE_STYLES "/infobar/") + id;
            const QString to = fakeInstalledDir(id);
            QDir().mkpath(to);
            QDirIterator it(from, QDir::Files, QDirIterator::Subdirectories);
            while (it.hasNext()) {
                const QString path = it.next();
                const QString target = to + QLatin1Char('/') + QDir(from).relativeFilePath(path);
                QDir().mkpath(QFileInfo(target).absolutePath());
                QFile::remove(target);
                QFile::copy(path, target);
            }
        } else if (kind == QLatin1String("remove")) {
            QDir(fakeInstalledDir(id)).removeRecursively();
        }
        qCInfo(lcBackend) << "Fake store:" << kind << id << (result.value(QStringLiteral("ok")).toBool() ? "done" : "failed");
        m_store[QStringLiteral("styles")] = fakeStoreStyles();
        if (kind == QLatin1String("list"))
            fakeCatalogState();
        m_store[QStringLiteral("job")] = QString();
        m_store[QStringLiteral("stage")] = QString();
        m_store[QStringLiteral("result")] = result;
        emit storeChanged();
    });
}

bool FakeBackend::storeList()
{
    fakeStoreJob(QStringLiteral("list"), QString());
    return true;
}

bool FakeBackend::storeInstall(const QString &kind, const QString &id)
{
    if (kind != QLatin1String("infobar") || !Styles::validId(id)) {
        emit storeRefused(QStringLiteral("badId"));
        return true;
    }
    if (!m_store.value(QStringLiteral("job")).toString().isEmpty()) {
        emit storeRefused(QStringLiteral("busy"));
        return true;
    }
    fakeStoreJob(QStringLiteral("install"), id);
    return true;
}

bool FakeBackend::storeRemove(const QString &kind, const QString &id)
{
    if (kind != QLatin1String("infobar") || !Styles::validId(id)) {
        emit storeRefused(QStringLiteral("badId"));
        return true;
    }
    fakeStoreJob(QStringLiteral("remove"), id);
    return true;
}
