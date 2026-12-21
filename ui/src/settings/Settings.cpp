#include "settings/Settings.h"

#include "design/JsonFile.h"
#include "logging/Log.h"

#include <QDir>
#include <QFile>
#include <QDateTime>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJSValue>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>

namespace {
constexpr int kFileVersion = 1;
const QString kDefaultProfile = QStringLiteral("default");
const QString kName = QStringLiteral("name");
const QString kIcon = QStringLiteral("icon");
const QString kCreated = QStringLiteral("created");
}

Settings::Settings(QObject *parent)
    : QObject(parent)
{
    // Offscreen screen tours use a temporary profile, never the owner's normal PC settings.
    const QString testPath = qEnvironmentVariable("NONAMEOS_TEST_SETTINGS");
    if (!testPath.isEmpty() && qEnvironmentVariable("QT_QPA_PLATFORM") == QLatin1String("offscreen")
        && !qEnvironmentVariable("NONAMEOS_SHOTS").isEmpty()) {
        m_path = testPath;
    } else {
        const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
        QDir().mkpath(dir);
        m_path = dir + QStringLiteral("/settings.json");
    }
    load();
}

Settings::Settings(const QString &path, QObject *parent)
    : QObject(parent)
    , m_path(path)
{
    load();
}

QStringList Settings::profileIcons()
{
    // Our own drawings (ui/assets/profile/<name>.svg), in the order the wizard shows them
    static const QStringList icons = { QStringLiteral("star"), QStringLiteral("moon"), QStringLiteral("sun"),
                                       QStringLiteral("leaf"), QStringLiteral("waves"), QStringLiteral("mountain"),
                                       QStringLiteral("music"), QStringLiteral("heart") };
    return icons;
}

bool Settings::validProfileId(const QString &id)
{
    // \A and \z: a line break at the end does not pass (plain $ would allow one)
    static const QRegularExpression pattern(QStringLiteral("\\A[a-z0-9][a-z0-9-]{0,31}\\z"));
    return pattern.match(id).hasMatch();
}

QString Settings::cleanProfileName(const QString &name)
{
    QString out;
    out.reserve(name.size());
    for (const QChar c : name) {
        const auto cat = c.category();
        out += (cat == QChar::Other_Control || cat == QChar::Separator_Line || cat == QChar::Separator_Paragraph)
                   ? QChar(QLatin1Char(' ')) : c;
    }
    out = out.simplified();
    if (out.size() > kMaxProfileName) {
        out.truncate(kMaxProfileName);
        if (out.back().isHighSurrogate())
            out.chop(1);
        out = out.trimmed();
    }
    return out;
}

QString Settings::profileName() const
{
    const QVariantMap profile = m_profiles.value(m_activeProfile).toMap();
    if (!profile.contains(kCreated))
        return {};   // older UI: the automatic "Default", never chosen
    return cleanProfileName(profile.value(kName).toString());
}

QString Settings::profileIcon() const
{
    const QString icon = m_profiles.value(m_activeProfile).toMap().value(kIcon).toString();
    return profileIcons().contains(icon) ? icon : profileIcons().first();
}

QVariantList Settings::profiles() const
{
    QVariantList list;
    for (auto it = m_profiles.cbegin(); it != m_profiles.cend(); ++it) {
        if (!validProfileId(it.key()))
            continue;
        const QVariantMap p = it.value().toMap();
        const QString icon = p.value(kIcon).toString();
        list.append(QVariantMap{
            { QStringLiteral("id"), it.key() },
            { kName, p.contains(kCreated) ? cleanProfileName(p.value(kName).toString()) : QString() },
            { kIcon, profileIcons().contains(icon) ? icon : profileIcons().first() },
            { kCreated, p.value(kCreated).toString() } });
    }
    return list;
}

bool Settings::setProfile(const QString &name, const QString &icon)
{
    if (!profileIcons().contains(icon)) {
        qCWarning(lcApp) << "Profile icon refused:" << icon.left(20);
        return false;
    }
    QVariantMap profile = m_profiles.value(m_activeProfile).toMap();
    profile[kName] = cleanProfileName(name);
    profile[kIcon] = icon;
    if (profile.value(kCreated).toString().isEmpty())
        profile[kCreated] = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    m_profiles[m_activeProfile] = profile;
    // The name is personal, not secret; the log keeps only its length
    qCInfo(lcApp).noquote() << QStringLiteral("Profile saved (%1): icon %2, name of %3 characters")
                                   .arg(m_activeProfile, icon).arg(profile[kName].toString().size());
    save();
    ++m_revision;
    emit profileChanged();
    emit valueChanged(QStringLiteral("profile"));
    return true;
}

void Settings::load()
{
    QVariantMap data;
    m_existedAtStart = QFileInfo::exists(m_path);
    if (m_existedAtStart) {
        data = JsonFile::load(m_path);
#ifndef Q_OS_WIN
        // An old file (older UI, or put back from a backup) may still be readable and writable by
        // every program until the next save: owner-only now (owner decision 2026-11-24, as save())
        const auto others = QFileDevice::ReadGroup | QFileDevice::WriteGroup | QFileDevice::ExeGroup
                            | QFileDevice::ReadOther | QFileDevice::WriteOther | QFileDevice::ExeOther;
        if (QFile::permissions(m_path) & others) {
            if (QFile::setPermissions(m_path, QFileDevice::ReadOwner | QFileDevice::WriteOwner))
                qCInfo(lcApp) << "Settings file made readable by its owner only";
            else
                qCWarning(lcApp) << "Could not make the settings file owner-only";
        }
#endif
    }

    m_activeProfile = data.value(QStringLiteral("activeProfile"), kDefaultProfile).toString();
    m_profiles = data.value(QStringLiteral("profiles")).toMap();
    m_device = data.value(QStringLiteral("device")).toMap();
    m_unknown = data;
    for (const QString &key : { QStringLiteral("version"), QStringLiteral("activeProfile"),
                                QStringLiteral("profiles"), QStringLiteral("device") })
        m_unknown.remove(key);

    // Only a well-formed id that is in the list may be active; anything else: "default"
    if (!validProfileId(m_activeProfile) || !m_profiles.contains(m_activeProfile))
        m_activeProfile = kDefaultProfile;

    if (!m_profiles.contains(m_activeProfile)) {
        QVariantMap profile;
        profile[QStringLiteral("name")] = QStringLiteral("Default");
        profile[QStringLiteral("settings")] = QVariantMap();
        m_profiles[m_activeProfile] = profile;
    }
    qCInfo(lcApp) << "Settings loaded from" << m_path << "profile:" << m_activeProfile;
}

QVariantMap Settings::profileSettings() const
{
    return m_profiles.value(m_activeProfile).toMap().value(QStringLiteral("settings")).toMap();
}

QVariant Settings::value(const QString &key, const QVariant &fallback) const
{
    return profileSettings().value(key, fallback);
}

namespace {
// Lists and objects made in QML arrive wrapped as a JavaScript value; settings.json would get
// null for them (seen on the box), so store plain lists and maps.
QVariant plain(const QVariant &value)
{
    if (value.metaType() == QMetaType::fromType<QJSValue>())
        return value.value<QJSValue>().toVariant();
    return value;
}
}

void Settings::setValue(const QString &key, const QVariant &input)
{
    const QVariant value = plain(input);
    QVariantMap profile = m_profiles.value(m_activeProfile).toMap();
    QVariantMap settings = profile.value(QStringLiteral("settings")).toMap();
    if (settings.value(key) == value)
        return;

    settings[key] = value;
    profile[QStringLiteral("settings")] = settings;
    m_profiles[m_activeProfile] = profile;

    // Log::mask hides the value if the key looks like a password or token.
    qCInfo(lcApp).noquote() << Log::mask(QStringLiteral("Setting changed (%1): %2=%3")
                                             .arg(m_activeProfile, key, value.toString()));
    save();
    ++m_revision;
    emit valueChanged(key);
}

QVariant Settings::deviceValue(const QString &key, const QVariant &fallback) const
{
    return m_device.value(key, fallback);
}

void Settings::setDeviceValue(const QString &key, const QVariant &input)
{
    const QVariant value = plain(input);
    if (m_device.value(key) == value)
        return;
    m_device[key] = value;
    qCInfo(lcApp).noquote() << Log::mask(QStringLiteral("Device setting changed: %1=%2").arg(key, value.toString()));
    save();
    ++m_revision;
    emit valueChanged(key);
}

bool Settings::save() const
{
    QVariantMap data = m_unknown;   // keys a newer UI wrote stay
    data[QStringLiteral("version")] = kFileVersion;
    data[QStringLiteral("activeProfile")] = m_activeProfile;
    data[QStringLiteral("profiles")] = m_profiles;
    if (!m_device.isEmpty())
        data[QStringLiteral("device")] = m_device;

    // QSaveFile writes to a temp file first, so a crash never leaves a half-written file.
    QSaveFile file(m_path);
    if (!file.open(QIODevice::WriteOnly)) {
        qCWarning(lcApp) << "Cannot save settings:" << file.errorString();
        return false;
    }
    file.write(QJsonDocument(QJsonObject::fromVariantMap(data)).toJson());
    if (!file.commit()) {
        qCWarning(lcApp) << "Cannot save settings:" << file.errorString();
        return false;
    }
    // Only root may change it (the box's umask left it writable by every program; it holds the
    // "setup done" flag). Owner decision 2026-11-24, docs/SECURITY.md "Setup wizard step 1".
    QFile::setPermissions(m_path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    return true;
}
