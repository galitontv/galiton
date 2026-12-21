#include "modules/Modules.h"

#include "design/JsonFile.h"
#include "logging/Log.h"

#include <QDir>
#include <QRegularExpression>

namespace {

const QString kModulesDir = QStringLiteral(":/modules");

// Returns "" when the manifest is valid, otherwise the reason.
QString problem(const QVariantMap &m, const QString &folder)
{
    static const QRegularExpression idPattern(QStringLiteral("^[a-z0-9]+$"));
    const QString id = m.value(QStringLiteral("id")).toString();
    const QString type = m.value(QStringLiteral("type")).toString();
    if (!idPattern.match(id).hasMatch())
        return QStringLiteral("id must be lowercase letters and digits");
    if (id != folder)
        return QStringLiteral("id does not match the folder name");
    if (m.value(QStringLiteral("version")).toString().isEmpty())
        return QStringLiteral("version is missing");
    if (m.value(QStringLiteral("name")).toMap().value(QStringLiteral("en")).toString().isEmpty())
        return QStringLiteral("English name is missing");
    if (type == QLatin1String("screen")) {
        if (m.value(QStringLiteral("entry")).toString().isEmpty())
            return QStringLiteral("screen module needs an entry");
    } else if (type == QLatin1String("handover")) {
        if (m.value(QStringLiteral("handover")).toString().isEmpty())
            return QStringLiteral("handover module needs a handover screen");
    } else {
        return QStringLiteral("type must be screen or handover");
    }
    return {};
}

}

Modules::Modules(QObject *parent)
    : QObject(parent)
{
    load();
}

void Modules::load()
{
    const QStringList folders = QDir(kModulesDir).entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString &folder : folders) {
        const QVariantMap manifest = JsonFile::load(kModulesDir + u'/' + folder + QStringLiteral("/manifest.json"));
        const QString reason = problem(manifest, folder);
        if (!reason.isEmpty()) {
            qCWarning(lcUi) << "Module" << folder << "skipped:" << reason;
            continue;
        }
        m_manifests.append(manifest);
    }
    qCInfo(lcUi) << "Modules loaded:" << m_manifests.size();
}

QVariantMap Modules::localized(const QVariantMap &manifest) const
{
    QVariantMap result = manifest;
    for (const QString &key : {QStringLiteral("name"), QStringLiteral("description")}) {
        const QVariantMap texts = manifest.value(key).toMap();
        result[key] = texts.value(m_language, texts.value(QStringLiteral("en"))).toString();
    }
    result.insert(QStringLiteral("enabledByDefault"), manifest.value(QStringLiteral("enabledByDefault"), true).toBool());
    result.insert(QStringLiteral("pro"), manifest.value(QStringLiteral("pro"), false).toBool());
    return result;
}

QVariantList Modules::all() const
{
    QVariantList list;
    for (const QVariantMap &manifest : m_manifests)
        list.append(localized(manifest));
    return list;
}

QVariantMap Modules::module(const QString &id) const
{
    for (const QVariantMap &manifest : m_manifests) {
        if (manifest.value(QStringLiteral("id")).toString() == id)
            return localized(manifest);
    }
    return {};
}

void Modules::setLanguage(const QString &code)
{
    if (code == m_language)
        return;
    m_language = code;
    emit changed();
}
