#include "i18n/Language.h"

#include "logging/Log.h"

#include <QCoreApplication>
#include <QGuiApplication>
#include <QLocale>
#include <QQmlEngine>

namespace {
// Order used by next(). Names are always shown in their own language.
const QList<QPair<QString, QString>> kLanguages = {
    { QStringLiteral("en"), QStringLiteral("English") },
    { QStringLiteral("fr"), QStringLiteral("Français") },
    { QStringLiteral("ar"), QStringLiteral("العربية") },
};
}

Language *Language::create(QQmlEngine *engine, QJSEngine *)
{
    return new Language(engine);
}

Language::Language(QQmlEngine *engine)
    : QObject(engine)
    , m_engine(engine)
    , m_code(QStringLiteral("en"))
{
    // English plural forms ("1 channel", "2 channels") come from its own small file
    if (m_translator.load(QStringLiteral(":/i18n/nonameos_en.qm")))
        QCoreApplication::installTranslator(&m_translator);
}

QStringList Language::available() const
{
    QStringList codes;
    for (const auto &language : kLanguages)
        codes << language.first;
    return codes;
}

QString Language::nativeNameOf(const QString &code) const
{
    for (const auto &language : kLanguages) {
        if (language.first == code)
            return language.second;
    }
    return code;
}

bool Language::setLanguage(const QString &code)
{
    if (!available().contains(code)) {
        qCWarning(lcUi) << "Unknown language" << code;
        return false;
    }
    if (code == m_code)
        return true;

    QCoreApplication::removeTranslator(&m_translator);
    // English is the source language: its file only holds plural forms, so the UI works without it.
    if (!m_translator.load(QStringLiteral(":/i18n/nonameos_%1.qm").arg(code))) {
        if (code != QLatin1String("en")) {
            qCWarning(lcUi) << "Translation file missing for" << code << "- staying on" << m_code;
            if (m_translator.load(QStringLiteral(":/i18n/nonameos_%1.qm").arg(m_code)))
                QCoreApplication::installTranslator(&m_translator);
            return false;
        }
    } else {
        QCoreApplication::installTranslator(&m_translator);
    }

    m_code = code;
    QLocale::setDefault(QLocale(code));
    QGuiApplication::setLayoutDirection(rtl() ? Qt::RightToLeft : Qt::LeftToRight);
    if (m_engine)
        m_engine->retranslate();
    qCInfo(lcUi) << "Language changed to" << code << (rtl() ? "(right-to-left)" : "");
    emit changed();
    return true;
}

void Language::next()
{
    const QStringList codes = available();
    setLanguage(codes.at((codes.indexOf(m_code) + 1) % codes.size()));
}
