#pragma once

#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariant>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

// Personal settings, always stored under the active profile. This store is the one place that
// knows the active profile: everything per profile reads it from here, never a hard-coded
// "default". Only one profile ("default") exists for now (docs/DECISIONS.md "Profiles").
// Saved to settings.json in the app data folder.
//
// File layout ("profiles" is the profile list, keyed by id):
//   { "version": 1, "activeProfile": "default",
//     "profiles": { "default": { "name": "Sami", "icon": "moon", "created": "2026-11-24T10:00:00Z",
//                                "settings": { "language": "en" } } },
//     "device": { "boxHost": "192.168.1.50" } }
// "icon" and "created" are added when the profile is saved (wizard or Settings). An entry without
// "created" comes from an older UI, whose automatic name "Default" was never chosen: shown as "Home".
// "device" holds settings of the box itself, shared by all profiles (never secrets:
// passwords stay in config.local.json). Keys this version does not know are kept as they are.
class Settings : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString activeProfile READ activeProfile NOTIFY profileChanged)
    // Goes up on every change, so QML bindings that read values can refresh.
    Q_PROPERTY(int revision READ revision NOTIFY valueChanged)
    // False only on the very first start of a fresh box (no settings.json yet): Main then
    // opens the setup wizard.
    Q_PROPERTY(bool existedAtStart READ existedAtStart CONSTANT)
    // The active profile's name ("" = "Home", translated by the screens) and icon (one of profileIcons)
    Q_PROPERTY(QString profileName READ profileName NOTIFY profileChanged)
    Q_PROPERTY(QString profileIcon READ profileIcon NOTIFY profileChanged)
    // [{ id, name, icon, created }] for a later "Who's watching" screen; only "default" for now
    Q_PROPERTY(QVariantList profiles READ profiles NOTIFY profileChanged)
    Q_PROPERTY(QStringList profileIcons READ profileIcons CONSTANT)

public:
    static constexpr int kMaxProfileName = 40;

    explicit Settings(QObject *parent = nullptr);
    // Tests: a settings file of their own
    explicit Settings(const QString &path, QObject *parent = nullptr);

    QString activeProfile() const { return m_activeProfile; }
    int revision() const { return m_revision; }
    bool existedAtStart() const { return m_existedAtStart; }
    QString profileName() const;
    QString profileIcon() const;
    QVariantList profiles() const;
    static QStringList profileIcons();

    Q_INVOKABLE QVariant value(const QString &key, const QVariant &fallback = {}) const;
    Q_INVOKABLE void setValue(const QString &key, const QVariant &value);
    Q_INVOKABLE QVariant deviceValue(const QString &key, const QVariant &fallback = {}) const;
    Q_INVOKABLE void setDeviceValue(const QString &key, const QVariant &value);
    // Name and icon of the active profile. The name is cleaned (cleanProfileName); an unknown icon
    // is refused (false, nothing saved).
    Q_INVOKABLE bool setProfile(const QString &name, const QString &icon);

    // Profile ids: small letters, digits and dashes, starting with a letter or digit, at most 32.
    static bool validProfileId(const QString &id);
    // No control characters or line breaks, spaces collapsed, at most kMaxProfileName characters.
    static QString cleanProfileName(const QString &name);

    QString filePath() const { return m_path; }

signals:
    void profileChanged();
    void valueChanged(const QString &key);

private:
    void load();
    bool save() const;
    QVariantMap profileSettings() const;

    QString m_path;
    QString m_activeProfile;
    QVariantMap m_profiles;
    QVariantMap m_device;
    QVariantMap m_unknown;   // top-level keys of the file this version does not use
    int m_revision = 0;
    bool m_existedAtStart = false;
};
