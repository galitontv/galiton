#pragma once

#include <QObject>
#include <QPointer>
#include <QStringList>
#include <QTranslator>
#include <QtQml/qqmlregistration.h>

class QQmlEngine;
class QJSEngine;

// Current UI language. Switching reloads all qsTr texts at once, no restart.
// Arabic turns on right-to-left layout (the window mirrors itself).
class Language : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString code READ code NOTIFY changed)
    Q_PROPERTY(QString nativeName READ nativeName NOTIFY changed)
    Q_PROPERTY(bool rtl READ rtl NOTIFY changed)
    Q_PROPERTY(QStringList available READ available CONSTANT)

public:
    static Language *create(QQmlEngine *engine, QJSEngine *);

    QString code() const { return m_code; }
    QString nativeName() const { return nativeNameOf(m_code); }
    bool rtl() const { return m_code == QLatin1String("ar"); }
    QStringList available() const;

    Q_INVOKABLE bool setLanguage(const QString &code);
    Q_INVOKABLE void next();
    Q_INVOKABLE QString nativeNameOf(const QString &code) const;

signals:
    void changed();

private:
    explicit Language(QQmlEngine *engine);

    QPointer<QQmlEngine> m_engine;
    QTranslator m_translator;
    QString m_code;
};
