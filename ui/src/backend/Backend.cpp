#include "backend/Backend.h"
#include "backend/AppIconImages.h"

#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QCryptographicHash>
#include <QLocale>
#include <QSet>
#include <QTimer>

#include <algorithm>
#include <climits>

#include "logging/Log.h"

#include <QUrl>

namespace {
Backend *s_instance = nullptr;
}

void Backend::setInstance(Backend *backend)
{
    s_instance = backend;
}

Backend *Backend::instance()
{
    return s_instance;
}

QString Backend::stepChannel(const QString &bouquetId, const QString &ref, int step) const
{
    const QVariantList list = channels(bouquetId);
    qsizetype index = -1;
    for (qsizetype i = 0; i < list.size() && index < 0; ++i) {
        if (list.at(i).toMap().value(QStringLiteral("ref")).toString() == ref)
            index = i;
    }
    if (index < 0)
        return QString();
    const qsizetype n = list.size();
    return list.at(((index + step) % n + n) % n).toMap().value(QStringLiteral("ref")).toString();
}

QVariantMap Backend::findChannel(int number, const QString &bouquetId) const
{
    if (m_indexedRevision != m_revision) {
        m_numberIndex.clear();
        for (const QVariant &bouquet : bouquets()) {
            const QString id = bouquet.toMap().value(QStringLiteral("id")).toString();
            for (const QVariant &entry : channels(id)) {
                const QVariantMap channel = entry.toMap();
                m_numberIndex[channel.value(QStringLiteral("number")).toInt()]
                    << qMakePair(channel.value(QStringLiteral("ref")).toString(), id);
            }
        }
        m_indexedRevision = m_revision;
    }
    const auto candidates = m_numberIndex.value(number);
    if (candidates.isEmpty())
        return {};
    auto pick = candidates.first();
    for (const auto &candidate : candidates) {
        if (candidate.second == bouquetId) {
            pick = candidate;
            break;
        }
    }
    return { { QStringLiteral("ref"), pick.first }, { QStringLiteral("bouquetId"), pick.second } };
}

bool Backend::isInternetRef(const QString &ref)
{
    static const QStringList kIptvTypes = { QStringLiteral("4097"), QStringLiteral("5001"),
                                            QStringLiteral("5002"), QStringLiteral("5003") };
    return kIptvTypes.contains(ref.section(QLatin1Char(':'), 0, 0));
}

// Enigma2 references for IPTV (4097, 5001, 5002, 5003) carry the stream
// address, percent-encoded, in their 11th field.
QString Backend::internetStreamUrl(const QString &ref)
{
    if (!isInternetRef(ref))
        return QString();
    const QString url = QUrl::fromPercentEncoding(ref.section(QLatin1Char(':'), 10, 10).toUtf8());
    return url.startsWith(QLatin1String("http")) ? url : QString();
}

// Tuner channels: the satellite comes from the reference's namespace
// (orbital position x 10 in its top 16 bits; above 1800 is west).
QString Backend::sourceText(const QString &ref)
{
    if (isInternetRef(ref))
        return QStringLiteral("IPTV");
    if (ref.section(QLatin1Char(':'), 0, 0) != QLatin1String("1"))
        return QString();
    const uint position = ref.section(QLatin1Char(':'), 6, 6).toUInt(nullptr, 16) >> 16;
    if (position == 0 || position >= 3600)
        return QString();
    return position > 1800
        ? QStringLiteral("%1°W").arg((3600 - position) / 10.0, 0, 'f', 1)
        : QStringLiteral("%1°E").arg(position / 10.0, 0, 'f', 1);
}

Backend *Backend::create(QQmlEngine *, QJSEngine *)
{
    if (!s_instance)
        qCCritical(lcBackend) << "No backend chosen before QML started";
    // The app owns the backend; QML must never delete it.
    QJSEngine::setObjectOwnership(s_instance, QJSEngine::CppOwnership);
    return s_instance;
}

QString Backend::displayName(const QString &name)
{
    QString out;
    out.reserve(name.size());
    for (const QChar c : name) {
        if (c.unicode() < 0x24B6 || c.unicode() > 0x24E9)
            out += c;
    }
    return out.simplified().isEmpty() ? name : out.simplified();
}

QVariantMap Backend::tracks() const
{
    return { { QStringLiteral("loaded"), true }, { QStringLiteral("available"), false } };
}

// Without a bridge (PC, fake data) the password step is a practice run: nothing is sent anywhere.
QVariantMap Backend::security() const
{
    return { { QStringLiteral("testMode"), true }, { QStringLiteral("passwordSet"), true },
             { QStringLiteral("webLogin"), false }, { QStringLiteral("ssh"), true }, { QStringLiteral("telnetFtp"), false },
             { QStringLiteral("minLength"), 8 }, { QStringLiteral("maxLength"), 64 } };
}

bool Backend::applySecurity(const QString &password, bool webLogin, bool ssh, bool telnetFtp)
{
    const bool tooShort = !password.isEmpty() && password.size() < 8;
    qCInfo(lcBackend) << "Password step (practice, no box): password" << (password.isEmpty() ? "kept" : "new")
                      << "web login" << webLogin << "SSH" << ssh << "telnet/FTP" << telnetFtp;
    QTimer::singleShot(300, this, [this, tooShort] {
        emit securityApplied(!tooShort, true, tooShort ? QStringLiteral("too short") : QString());
    });
    return true;
}

// Without a bridge (PC with OpenWebif) nothing can be checked or installed.
QVariantMap Backend::softwareUpdate() const
{
    return { { QStringLiteral("canCheck"), false }, { QStringLiteral("reason"), QStringLiteral("noBridge") },
             { QStringLiteral("installed"), QVariantMap() }, { QStringLiteral("job"), QString() },
             { QStringLiteral("result"), QVariant() } };
}

QString Backend::languageName(const QString &code)
{
    // Channels send ISO 639 codes, sometimes two at once ("eng/deu"): the first one counts.
    const QString first = code.section(QLatin1Char('/'), 0, 0).trimmed().toLower();
    if (first.size() < 2 || first.size() > 3)
        return QString();
    QLocale::Language language = QLocale::codeToLanguage(first, QLocale::AnyLanguageCode);
    // Old bibliographic codes some channels still send
    static const QHash<QString, QLocale::Language> legacy = {
        { QStringLiteral("ger"), QLocale::German }, { QStringLiteral("fre"), QLocale::French },
        { QStringLiteral("dut"), QLocale::Dutch }, { QStringLiteral("gre"), QLocale::Greek },
        { QStringLiteral("chi"), QLocale::Chinese }, { QStringLiteral("per"), QLocale::Persian },
        { QStringLiteral("cze"), QLocale::Czech }, { QStringLiteral("alb"), QLocale::Albanian },
    };
    if (language == QLocale::AnyLanguage || language == QLocale::C)
        language = legacy.value(first, QLocale::AnyLanguage);
    if (language == QLocale::AnyLanguage || language == QLocale::C)
        return QString();
    // nativeLanguageName() says "American English" for English, so English keeps its plain name.
    QString name = language == QLocale::English ? QStringLiteral("English") : QLocale(language).nativeLanguageName();
    if (name.isEmpty())
        name = QLocale::languageToString(language);
    if (!name.isEmpty())
        name[0] = name[0].toUpper();
    return name;
}

QString Backend::searchKey(const QString &text)
{
    // Split letters from their accents (é -> e + ́), then drop the accents and Arabic vowel marks.
    const QString decomposed = text.normalized(QString::NormalizationForm_KD).toCaseFolded();
    QString key;
    key.reserve(decomposed.size());
    for (QChar c : decomposed) {
        if (c.category() == QChar::Mark_NonSpacing || c == QChar(0x0640))   // marks, Arabic tatweel
            continue;
        switch (c.unicode()) {
        case 0x0623: case 0x0625: case 0x0622: case 0x0671: c = QChar(0x0627); break;   // alef forms -> ا
        case 0x0629: c = QChar(0x0647); break;   // ة -> ه
        case 0x0649: c = QChar(0x064A); break;   // ى -> ي
        default: break;
        }
        key.append(c);
    }
    return key.simplified();
}

bool Backend::allChannelsLoaded() const
{
    for (const QVariant &b : bouquets()) {
        if (!channelsLoaded(b.toMap().value(QStringLiteral("id")).toString()))
            return false;
    }
    return true;
}

QVariantList Backend::searchChannels(const QString &query, int limit) const
{
    const QString q = searchKey(query);
    if (q.isEmpty() || limit <= 0)
        return {};
    if (m_searchRevision != revision()) {
        m_searchKeys.clear();
        m_searchRevision = revision();
    }
    bool isNumber = false;
    const int number = q.toInt(&isNumber);

    struct Hit { int rank; int number; QVariantMap item; };
    QList<Hit> hits;
    QSet<QString> seen;
    for (const QVariant &b : bouquets()) {
        const QVariantMap bouquet = b.toMap();
        const QString bouquetId = bouquet.value(QStringLiteral("id")).toString();
        // channels() also asks the box for a bouquet not loaded yet
        for (const QVariant &c : channels(bouquetId)) {
            const QVariantMap ch = c.toMap();
            const QString ref = ch.value(QStringLiteral("ref")).toString();
            if (ref.isEmpty() || seen.contains(ref))
                continue;
            auto key = m_searchKeys.constFind(ref);
            if (key == m_searchKeys.cend())
                key = m_searchKeys.insert(ref, searchKey(ch.value(QStringLiteral("name")).toString()));
            const int at = key->indexOf(q);
            const int chNumber = ch.value(QStringLiteral("number")).toInt();
            int rank;
            if (isNumber && chNumber == number)
                rank = 0;                                   // the channel with that number
            else if (at == 0)
                rank = 1;                                   // name starts with it
            else if (at > 0 && !key->at(at - 1).isLetterOrNumber())
                rank = 2;                                   // a word starts with it
            else if (at > 0)
                rank = 3;                                   // somewhere inside
            else
                continue;
            seen.insert(ref);
            QVariantMap item = ch;
            item.insert(QStringLiteral("bouquetId"), bouquetId);
            item.insert(QStringLiteral("bouquetName"), bouquet.value(QStringLiteral("name")));
            hits.append({ rank, chNumber > 0 ? chNumber : INT_MAX, item });
        }
    }
    std::stable_sort(hits.begin(), hits.end(), [](const Hit &a, const Hit &b) {
        return a.rank != b.rank ? a.rank < b.rank : a.number < b.number;
    });
    QVariantList result;
    for (int i = 0; i < hits.size() && i < limit; ++i)
        result.append(hits.at(i).item);
    return result;
}

QVariantMap Backend::bouquetSummary(const QString &bouquetId) const
{
    const QVariantList list = channels(bouquetId);   // also asks the box when not loaded yet
    int internet = 0;
    for (const QVariant &c : list) {
        if (isInternetRef(c.toMap().value(QStringLiteral("ref")).toString()))
            ++internet;
    }
    return { { QStringLiteral("loaded"), channelsLoaded(bouquetId) }, { QStringLiteral("count"), list.size() },
             { QStringLiteral("internet"), internet }, { QStringLiteral("tuner"), list.size() - internet } };
}

QString Backend::channelKey(const QString &ref)
{
    return QString::fromLatin1(QCryptographicHash::hash(ref.toUtf8(), QCryptographicHash::Sha256).toHex().left(16));
}

QVariantList Backend::channelsByKey(const QStringList &keys) const
{
    if (keys.isEmpty())
        return {};
    if (m_keyRevision != revision()) {
        m_byKey.clear();
        for (const QVariant &b : bouquets()) {
            const QString bouquetId = b.toMap().value(QStringLiteral("id")).toString();
            // channels() also asks the box for a bouquet not loaded yet
            for (const QVariant &c : channels(bouquetId)) {
                QVariantMap ch = c.toMap();
                const QString key = channelKey(ch.value(QStringLiteral("ref")).toString());
                if (m_byKey.contains(key))
                    continue;   // the first bouquet that has the channel
                ch.insert(QStringLiteral("bouquetId"), bouquetId);
                m_byKey.insert(key, ch);
            }
        }
        m_keyRevision = revision();
    }
    QVariantList result;
    for (const QString &key : keys) {
        const auto it = m_byKey.constFind(key);
        if (it != m_byKey.cend())
            result.append(*it);
    }
    return result;
}

QVariantMap Backend::tileFor(const QString &id, const QString &folder, const QVariantMap &boxFiles) const
{
    static const QRegularExpression safeName(QStringLiteral("^[a-z0-9][a-z0-9_-]{0,59}$"));
    static const QRegularExpression colour(QStringLiteral("^#[0-9a-f]{6}$"));
    QString tile = boxFiles.value(QStringLiteral("tile")).toString();
    QString logo = boxFiles.value(QStringLiteral("logo")).toString();
    QString glow = boxFiles.value(QStringLiteral("glow")).toString();
    const QString full = m_tileFolder + QStringLiteral("/full/") + folder + QStringLiteral(".jpg");
    if (!m_tileFolder.isEmpty() && safeName.match(folder).hasMatch() && QFile::exists(full)) {
        tile = full;
        logo = m_tileFolder + QStringLiteral("/logo/") + folder + QStringLiteral(".png");
        QFile colours(m_tileFolder + QStringLiteral("/glow.json"));
        glow = colours.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(colours.readAll()).object().value(folder).toString() : QString();
    }
    AppIconImages *images = AppIconImages::instance();
    return { { QStringLiteral("tile"), tile.isEmpty() ? QString() : images->addTileFile(id, tile) },
             { QStringLiteral("logo"), logo.isEmpty() ? QString() : images->addLogoFile(id, logo) },
             { QStringLiteral("glow"), colour.match(glow).hasMatch() ? glow : QString() } };
}

QString Backend::pluginName(const QString &id) const
{
    for (const QVariant &entry : m_plugins) {
        const QVariantMap plugin = entry.toMap();
        if (plugin.value(QStringLiteral("id")).toString() == id)
            return plugin.value(QStringLiteral("name")).toString();
    }
    return QString();
}
