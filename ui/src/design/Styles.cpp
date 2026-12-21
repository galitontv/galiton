// SECURITY-CRITICAL (lets QML code from a folder run in the UI): needs human review. See Styles.h.
#include "Styles.h"

#include <QCoreApplication>
#include <QDir>
#include <QDirIterator>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QUrl>

#include "SafeFile.h"
#include "logging/Log.h"

namespace {
QString g_folder;
bool g_onBox = false;
int g_uiRevision = 0;

const QStringList slotNames = { QStringLiteral("infobar") };   // channelList, home: later phases
const QStringList knownNeeds = { QStringLiteral("video"), QStringLiteral("tracks") };
constexpr qint64 maxManifest = 64 * 1024;
constexpr int maxFiles = 64;
constexpr qint64 maxTotal = 8 * 1024 * 1024;

QString moduleUrl(const char *file)
{
    return QStringLiteral("qrc:/qt/qml/NoNameOS/qml/components/") + QLatin1String(file);
}

QVariantMap builtin(const char *id, const QString &url = {}, const QString &top = {}, const QStringList &needs = {})
{
    return { { QStringLiteral("id"), QLatin1String(id) }, { QStringLiteral("slot"), QStringLiteral("infobar") },
             { QStringLiteral("builtin"), true }, { QStringLiteral("url"), url },
             { QStringLiteral("topUrl"), top }, { QStringLiteral("needs"), needs } };
}

// A plain file name inside the package (no folders, no "..").
bool plainFile(const QString &name, const QString &suffix)
{
    static const QRegularExpression re(QStringLiteral("^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}$"));
    return re.match(name).hasMatch() && name.endsWith(suffix) && !name.contains(QLatin1String(".."));
}

// The tile's colours (manifest "tile": { "background", "accent" }, #RRGGBB); a wrong or missing one is left out
QVariantMap tileColors(const QJsonValue &value)
{
    static const QRegularExpression re(QStringLiteral("^#[0-9A-Fa-f]{6}$"));
    QVariantMap result;
    const QJsonObject object = value.toObject();
    for (const QString &key : { QStringLiteral("background"), QStringLiteral("accent") }) {
        const QString color = object.value(key).toString();
        if (re.match(color).hasMatch())
            result.insert(key, color);
    }
    return result;
}

// "What it shows" chips of one language: 1..8 plain strings of 1..40 characters, no control characters
QStringList chips(const QJsonValue &value, bool *ok)
{
    *ok = false;
    const QJsonArray list = value.toArray();
    if (!value.isArray() || list.isEmpty() || list.size() > 8)
        return {};
    QStringList result;
    for (const QJsonValue &chip : list) {
        if (!chip.isString())
            return {};
        const QString text = chip.toString().trimmed();
        if (text.isEmpty() || text.size() > 40)
            return {};
        for (const QChar c : text) {
            if (c.unicode() < 0x20 || (c.unicode() >= 0x7f && c.unicode() < 0xa0))
                return {};
        }
        result << text;
    }
    *ok = true;
    return result;
}

// The banner in Apps > Infobars (manifest "banner", ui/styles/README.md): a known layout, all eight #RRGGBB
// colours and the chips per language. Only data our own banner draws. A wrong layout or colour: no banner
// (theme colours); a wrong chip list: that language left out. Same rules as the bridge's store catalog.
QVariantMap bannerInfo(const QJsonValue &value, const QString &id)
{
    static const QRegularExpression colourRe(QStringLiteral("^#[0-9A-Fa-f]{6}$"));
    static const QStringList layouts = { QStringLiteral("cards"), QStringLiteral("fade") };
    static const QStringList keys = { QStringLiteral("background"), QStringLiteral("accent"), QStringLiteral("frame"),
                                      QStringLiteral("hotFrom"), QStringLiteral("hotTo"), QStringLiteral("cold"),
                                      QStringLiteral("soft"), QStringLiteral("mark") };
    if (value.isUndefined())
        return {};
    const QJsonObject object = value.toObject();
    const QString layout = object.value(QStringLiteral("layout")).toString();
    const QJsonObject colourObject = object.value(QStringLiteral("colours")).toObject();
    QVariantMap colours;
    for (const QString &key : keys) {
        const QString colour = colourObject.value(key).toString();
        if (!colourRe.match(colour).hasMatch())
            break;
        colours.insert(key, colour.toLower());
    }
    if (!layouts.contains(layout) || colours.size() != keys.size()) {
        qCWarning(lcApp) << "Style banner breaks a rule, theme colours used:" << id;
        return {};
    }
    QVariantMap shows;
    const QJsonObject showObject = object.value(QStringLiteral("shows")).toObject();
    for (const QString &code : { QStringLiteral("en"), QStringLiteral("fr"), QStringLiteral("ar") }) {
        bool ok = false;
        const QStringList list = chips(showObject.value(code), &ok);
        if (ok)
            shows.insert(code, list);
    }
    return { { QStringLiteral("layout"), layout }, { QStringLiteral("colours"), colours }, { QStringLiteral("shows"), shows } };
}

QVariantMap texts(const QJsonValue &value)
{
    QVariantMap result;
    const QJsonObject object = value.toObject();
    for (const QString &code : { QStringLiteral("en"), QStringLiteral("fr"), QStringLiteral("ar") }) {
        const QString text = object.value(code).toString().left(300);
        if (!text.isEmpty())
            result.insert(code, text);
    }
    return result;
}
}

Styles::Styles(QObject *parent)
    : QObject(parent)
{
    rescan();
}

void Styles::configure(const QString &folder, bool onBox, int uiRevision)
{
    g_folder = folder;
    g_onBox = onBox;
    g_uiRevision = uiRevision;
}

QString Styles::defaultFolder(bool onBox)
{
    const QString env = qEnvironmentVariable("NONAMEOS_STYLES");
    if (!env.isEmpty())
        return env;
    return onBox ? QStringLiteral("/usr/share/nonameos/styles")
                 : QCoreApplication::applicationDirPath() + QStringLiteral("/styles");
}

bool Styles::validId(const QString &id)
{
    static const QRegularExpression re(QStringLiteral("^[a-z0-9][a-z0-9-]{0,31}$"));
    return re.match(id).hasMatch();
}

QVariantList Styles::builtins(const QString &slot)
{
    if (slot != QLatin1String("infobar"))
        return {};
    // Cinematic left the image on 4 Dec: a store package now (ui/styles/infobar/cinematic)
    return { builtin("minimal"), builtin("detailed"),
             builtin("unified", moduleUrl("UnifiedInfobar.qml")),
             // Broadcast (5 Dec): owner's reference picture, built in; to be tuned
             builtin("broadcast", moduleUrl("BroadcastInfobar.qml"), moduleUrl("BroadcastTop.qml"), { QStringLiteral("video") }) };
}

QVariantMap Styles::readPackage(const QString &dir, const QString &slot, bool onBox, int uiRevision, QString *why)
{
    auto fail = [why](const QString &reason) {
        if (why)
            *why = reason;
        return QVariantMap();
    };
    QString reason;
    const QFileInfo folder(dir);
    if (!folder.isDir() || !SafeFile::check(dir, onBox, &reason))
        return fail(QStringLiteral("folder: ") + (reason.isEmpty() ? QStringLiteral("not a folder") : reason));
    // Every file in the package: no links, root's own on the box, limited number and size
    int files = 0;
    qint64 total = 0;
    QDirIterator it(dir, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System,
                    QDirIterator::Subdirectories);
    while (it.hasNext()) {
        const QString path = it.next();
        if (!SafeFile::check(path, onBox, &reason))
            return fail(QDir(dir).relativeFilePath(path) + QStringLiteral(": ") + reason);
        if (++files > maxFiles)
            return fail(QStringLiteral("too many files"));
        total += QFileInfo(path).size();
        if (total > maxTotal)
            return fail(QStringLiteral("too large"));
    }
    const QString manifestPath = dir + QStringLiteral("/manifest.json");
    QFile file(manifestPath);
    if (!QFileInfo(manifestPath).isFile())
        return fail(QStringLiteral("no manifest.json"));
    if (file.size() > maxManifest)
        return fail(QStringLiteral("manifest.json too large"));
    if (!file.open(QIODevice::ReadOnly))
        return fail(QStringLiteral("manifest.json unreadable"));
    QJsonParseError error;
    const QJsonDocument doc = QJsonDocument::fromJson(file.readAll(), &error);
    if (error.error != QJsonParseError::NoError || !doc.isObject())
        return fail(QStringLiteral("manifest.json is not a JSON object"));
    const QJsonObject m = doc.object();

    if (m.value(QStringLiteral("format")).toInt() != formatVersion)
        return fail(QStringLiteral("unknown format"));
    const QString id = m.value(QStringLiteral("id")).toString();
    if (!validId(id) || id != folder.fileName())
        return fail(QStringLiteral("id must be lowercase letters, digits and '-', same as the folder"));
    if (m.value(QStringLiteral("slot")).toString() != slot || !slotNames.contains(slot))
        return fail(QStringLiteral("wrong slot"));
    const int contract = m.value(QStringLiteral("contract")).toInt();
    if (contract < 1 || contract > infobarContract)
        return fail(QStringLiteral("needs a newer interface (contract %1)").arg(contract));
    const int minUi = m.value(QStringLiteral("minUi")).toInt();
    if (uiRevision > 0 && minUi > uiRevision)
        return fail(QStringLiteral("needs interface r%1 or newer").arg(minUi));
    const QVariantMap names = texts(m.value(QStringLiteral("name")));
    if (!names.contains(QStringLiteral("en")))
        return fail(QStringLiteral("no English name"));
    const QString entry = m.value(QStringLiteral("entry")).toString();
    if (!plainFile(entry, QStringLiteral(".qml")) || !QFileInfo(dir + QLatin1Char('/') + entry).isFile())
        return fail(QStringLiteral("entry file missing"));
    const QString top = m.value(QStringLiteral("top")).toString();
    if (!top.isEmpty() && (!plainFile(top, QStringLiteral(".qml")) || !QFileInfo(dir + QLatin1Char('/') + top).isFile()))
        return fail(QStringLiteral("top file missing"));
    const QString preview = m.value(QStringLiteral("preview")).toString();
    const bool hasPreview = !preview.isEmpty() && plainFile(preview, QStringLiteral(".png"))
                            && QFileInfo(dir + QLatin1Char('/') + preview).isFile();
    QStringList needs;
    for (const QJsonValue &need : m.value(QStringLiteral("needs")).toArray()) {
        if (!knownNeeds.contains(need.toString()))
            return fail(QStringLiteral("unknown need: ") + need.toString());
        needs << need.toString();
    }
    QVariantMap frame;
    const QJsonObject f = m.value(QStringLiteral("frame")).toObject();
    for (const QString &key : { QStringLiteral("x"), QStringLiteral("bottom") }) {
        if (f.contains(key))
            frame.insert(key, qBound(0.0, f.value(key).toDouble(), 200.0));
    }
    const QString base = QDir(dir).absolutePath() + QLatin1Char('/');
    return {
        { QStringLiteral("id"), id },
        { QStringLiteral("slot"), slot },
        { QStringLiteral("builtin"), false },
        { QStringLiteral("url"), QUrl::fromLocalFile(base + entry).toString() },
        { QStringLiteral("topUrl"), top.isEmpty() ? QString() : QUrl::fromLocalFile(base + top).toString() },
        { QStringLiteral("preview"), hasPreview ? QUrl::fromLocalFile(base + preview).toString() : QString() },
        { QStringLiteral("frame"), frame },
        { QStringLiteral("tile"), tileColors(m.value(QStringLiteral("tile"))) },
        { QStringLiteral("banner"), bannerInfo(m.value(QStringLiteral("banner")), id) },
        { QStringLiteral("needs"), needs },
        { QStringLiteral("names"), names },
        { QStringLiteral("descriptions"), texts(m.value(QStringLiteral("description"))) },
        { QStringLiteral("credits"), texts(m.value(QStringLiteral("credit"))) },
        { QStringLiteral("version"), m.value(QStringLiteral("version")).toString().left(32) },
        { QStringLiteral("author"), m.value(QStringLiteral("author")).toString().left(80) },
        { QStringLiteral("licence"), m.value(QStringLiteral("licence")).toString().left(80) },
        { QStringLiteral("folder"), QDir(dir).absolutePath() },
    };
}

void Styles::rescan()
{
    QVariantList found;
    const QString root = g_folder.isEmpty() ? defaultFolder(g_onBox) : g_folder;
    for (const QString &slot : slotNames) {
        const QString slotDir = root + QLatin1Char('/') + slot;
        if (!QFileInfo(slotDir).isDir())
            continue;
        QString why;
        if (!SafeFile::check(root, g_onBox, &why) || !SafeFile::check(slotDir, g_onBox, &why)) {
            qCWarning(lcApp) << "Styles folder ignored:" << slotDir << why;
            continue;
        }
        const QStringList ids = QDir(slotDir).entryList(QDir::Dirs | QDir::NoDotAndDotDot | QDir::Hidden, QDir::Name);
        for (const QString &id : ids) {
            const QVariantMap style = readPackage(slotDir + QLatin1Char('/') + id, slot, g_onBox, g_uiRevision, &why);
            if (style.isEmpty()) {
                qCWarning(lcApp) << "Style package skipped:" << slot << id << why;
                continue;
            }
            qCInfo(lcApp) << "Style package:" << slot << id << style.value(QStringLiteral("version")).toString();
            found << style;
        }
    }
    m_packages = found;
    ++m_revision;
    emit changed();
}

QVariantList Styles::list(const QString &slot) const
{
    QVariantList result = builtins(slot);
    for (const QVariant &style : m_packages) {
        if (style.toMap().value(QStringLiteral("slot")).toString() == slot)
            result << style;
    }
    return result;
}

QVariantMap Styles::find(const QString &slot, const QString &id) const
{
    for (const QVariant &style : list(slot)) {
        if (style.toMap().value(QStringLiteral("id")).toString() == id)
            return style.toMap();
    }
    return {};
}

bool Styles::installed(const QString &slot, const QString &id) const
{
    const QVariantMap style = find(slot, id);
    return !style.isEmpty() && !style.value(QStringLiteral("builtin")).toBool();
}
