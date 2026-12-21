#pragma once

#include <QList>
#include <QObject>
#include <QString>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

// Built-in modules, read from modules/<id>/manifest.json (format in
// ui/modules/README.md). Broken manifests are logged and skipped, so one bad
// module never stops the app. On/off per profile is stored in Settings as
// "module.<id>"; the Settings screen for it comes later.
//
// Module map for QML: { id, version, name, description, type, entry,
//                       handover, icon, enabledByDefault, pro, permissions }
// name and description are already in the current language.
class Modules : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QVariantList all READ all NOTIFY changed)

public:
    explicit Modules(QObject *parent = nullptr);

    QVariantList all() const;
    Q_INVOKABLE QVariantMap module(const QString &id) const;

    // Picks the language for name/description (falls back to English).
    Q_INVOKABLE void setLanguage(const QString &code);

signals:
    void changed();

private:
    void load();
    QVariantMap localized(const QVariantMap &manifest) const;

    QList<QVariantMap> m_manifests;
    QString m_language = QStringLiteral("en");
};
