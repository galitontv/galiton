#pragma once

#include <QObject>
#include <QString>
#include <QtQml/qqmlregistration.h>
#include <QVariantMap>

// Product name and logo from branding/branding.json. The only place the name lives.
class Branding : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString name READ name CONSTANT)
    Q_PROPERTY(QString logoMain READ logoMain CONSTANT)
    Q_PROPERTY(QString logoAccent READ logoAccent CONSTANT)
    // "picture": components/Logo.qml shows the name pictures from the branding folder; anything else: text
    Q_PROPERTY(QString logoMark READ logoMark CONSTANT)
    Q_PROPERTY(QString website READ website CONSTANT)
    Q_PROPERTY(QString supportUrl READ supportUrl CONSTANT)
    // Release label shown before the version in Settings -> About ("Beta 1"; "" for none)
    Q_PROPERTY(QString release READ release CONSTANT)
    // Where the source code is published ("" until the public beta). About -> Licenses.
    Q_PROPERTY(QString sourceUrl READ sourceUrl CONSTANT)
    // Who makes it (Settings -> About -> Made by; "" hides the row)
    Q_PROPERTY(QString author READ author CONSTANT)

public:
    explicit Branding(QObject *parent = nullptr);

    QString name() const { return m_name; }
    QString logoMain() const { return m_logoMain; }
    QString logoAccent() const { return m_logoAccent; }
    QString logoMark() const { return m_logoMark; }
    QString website() const { return m_website; }
    QString supportUrl() const { return m_supportUrl; }
    QString sourceUrl() const { return m_sourceUrl; }
    QString release() const { return m_release; }
    QString author() const { return m_author; }
    // The image's components and licences (About -> Licenses), made by build/tools/licenses.py:
    // { image, built, components: [{ name, version, licence, kind, packages }] }
    Q_INVOKABLE QVariantMap licences() const;
    static QString machineIn(const QString &info);   // the box's name in the text of enigma.info

private:
    QString m_name;
    QString m_logoMain;
    QString m_logoAccent;
    QString m_logoMark;
    QString m_website;
    QString m_supportUrl;
    QString m_sourceUrl;
    QString m_release;
    QString m_author;
};
