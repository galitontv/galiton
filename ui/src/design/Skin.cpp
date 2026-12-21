#include "design/Skin.h"

#include "design/JsonFile.h"
#include "design/ThemeCheck.h"
#include "design/ThemeStyle.h"
#include "logging/Log.h"

#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>

namespace {
int g_uiRevision = 0;

QString themePath(const QString &skinName)
{
    return QStringLiteral(":/skins/%1/theme.json").arg(skinName);
}

// The Default theme's values: the list of everything a theme can set and what replaces a wrong value.
const QVariantMap &defaultValues()
{
    static const QVariantMap values = JsonFile::load(themePath(QStringLiteral("default"))).value(QStringLiteral("values")).toMap();
    return values;
}
}

void Skin::setUiRevision(int revision)
{
    g_uiRevision = revision;
}

Skin::Skin(QObject *parent)
    : QObject(parent)
{
    load(QStringLiteral("default"));
}

// Every theme goes through the checker (format 1, ui/skins/README.md): only known values, each in its
// safe range, are used; what a theme leaves out or gets wrong comes from the Default theme.
ThemeCheck::Result Skin::read(const QString &skinName)
{
    return ThemeCheck::readFile(themePath(skinName), defaultValues(), g_uiRevision);
}

bool Skin::load(const QString &skinName)
{
    ThemeCheck::Result theme = read(skinName);
    for (const QString &note : theme.notes)
        qCWarning(lcUi) << "Theme" << skinName << "-" << note;
    if (!theme.ok && skinName == QLatin1String("default") && !defaultValues().isEmpty()) {
        // Never happens with the built-in file (tst_themes); if it did, Default is still used as it is
        qCCritical(lcUi) << "Default theme failed its check:" << theme.refused << "- used unchecked";
        theme.ok = true;
        theme.values = defaultValues();
        theme.info = { { QStringLiteral("id"), skinName }, { QStringLiteral("name"), QStringLiteral("Default") } };
    }
    if (!theme.ok) {
        qCWarning(lcUi) << "Theme" << skinName << "refused:" << theme.refused << "- keeping"
                        << (m_name.isEmpty() ? QStringLiteral("built-in defaults") : m_name);
        return false;
    }
    m_name = skinName;
    m_info = theme.info;
    m_base = theme.values;
    m_choices = theme.choices;
    m_tokens = m_base;
    qCInfo(lcUi) << "Skin loaded:" << skinName << m_info.value(QStringLiteral("name")).toString();
    if (!m_style.isEmpty() && !applyStyle(m_style)) {
        qCWarning(lcUi) << "Theme style not used with" << skinName;   // kept in the profile, tried again with the next theme
    }
    emit changed();
    return true;
}

bool Skin::applyStyle(const QVariantMap &style)
{
    QStringList notes;
    const QVariantMap layer = ThemeStyle::layer(m_base, style, m_choices, &notes);
    for (const QString &note : notes)
        qCWarning(lcUi) << "Theme" << m_name << "-" << note;
    if (layer.isEmpty()) {
        m_tokens = m_base;
        return true;
    }
    // The same checker as any theme: ranges and readable text
    const QVariantMap theme = { { QStringLiteral("format"), ThemeCheck::formatVersion }, { QStringLiteral("id"), m_name },
                                { QStringLiteral("name"), m_info.value(QStringLiteral("name")) },
                                { QStringLiteral("values"), ThemeStyle::merged(m_base, layer) } };
    const ThemeCheck::Result checked = ThemeCheck::check(theme, defaultValues(), 0);
    if (!checked.ok) {
        qCWarning(lcUi) << "Theme style refused with" << m_name << ":" << checked.refused;
        m_tokens = m_base;
        return false;
    }
    for (const QString &note : checked.notes) {
        if (!note.startsWith(QLatin1String("author")) && !note.startsWith(QLatin1String("version")) && !note.startsWith(QLatin1String("licence")))
            qCWarning(lcUi) << "Theme style with" << m_name << "-" << note;
    }
    m_tokens = checked.values;
    return true;
}

bool Skin::setStyle(const QVariantMap &style)
{
    QVariantMap clean;
    for (auto it = style.constBegin(); it != style.constEnd(); ++it) {
        if (!it.value().toString().isEmpty())
            clean.insert(it.key(), it.value().toString());
    }
    if (clean == m_style)
        return true;
    if (!applyStyle(clean)) {
        applyStyle(m_style);   // back to the choices that worked
        return false;
    }
    m_style = clean;
    qCInfo(lcUi) << "Theme style:" << (m_style.isEmpty() ? QStringLiteral("theme's own") : QString::fromUtf8(QJsonDocument(QJsonObject::fromVariantMap(m_style)).toJson(QJsonDocument::Compact)));
    emit changed();
    return true;
}

QStringList Skin::styleSettings() const
{
    return ThemeStyle::settings();
}

QStringList Skin::styleChoices(const QString &setting) const
{
    return ThemeStyle::choices(setting, m_choices);
}

QString Skin::styleChoiceName(const QString &setting, const QString &id) const
{
    return ThemeStyle::themeChoiceName(setting, id, m_choices);
}

QStringList Skin::available() const
{
    return QDir(QStringLiteral(":/skins")).entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
}

QString Skin::displayName(const QString &skinName) const
{
    if (skinName == m_name)
        return m_info.value(QStringLiteral("name"), skinName).toString();
    return read(skinName).info.value(QStringLiteral("name"), skinName).toString();
}

QString Skin::problem(const QString &skinName) const
{
    const ThemeCheck::Result theme = read(skinName);
    return theme.ok ? QString() : theme.refused;
}
