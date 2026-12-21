#pragma once

#include <QObject>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

#include "design/ThemeCheck.h"

// The active skin's design tokens, read from skins/<name>/theme.json (theme format 1, checked by ThemeCheck).
// QML uses it only through the Tokens singleton, never directly in screens.
class Skin : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString name READ name NOTIFY changed)
    Q_PROPERTY(QVariantMap tokens READ tokens NOTIFY changed)
    // The profile's "Theme style" choices in use ({ setting: choice id }, ThemeStyle); empty = the theme as it is
    Q_PROPERTY(QVariantMap style READ style NOTIFY changed)
    // Skin folder names found in skins/, sorted.
    Q_PROPERTY(QStringList available READ available CONSTANT)

public:
    explicit Skin(QObject *parent = nullptr);

    QString name() const { return m_name; }
    QVariantMap tokens() const { return m_tokens; }
    QVariantMap style() const { return m_style; }
    QStringList available() const;

    // The skin's own name from its theme.json ("Default"), or the folder name.
    Q_INVOKABLE QString displayName(const QString &skinName) const;

    Q_INVOKABLE bool load(const QString &skinName);

    // Theme style (step B2): applies the profile's choices over the current theme. False (and nothing
    // changes) when the result would be refused, for example text that becomes hard to read.
    Q_INVOKABLE bool setStyle(const QVariantMap &style);
    Q_INVOKABLE QStringList styleSettings() const;
    Q_INVOKABLE QStringList styleChoices(const QString &setting) const;
    // The theme's own name for one of its accent choices, or "" for ours (translated in QML)
    Q_INVOKABLE QString styleChoiceName(const QString &setting, const QString &id) const;

    // Why a theme cannot be used (one line), or empty when it can.
    Q_INVOKABLE QString problem(const QString &skinName) const;

    // This interface's revision, for themes that need a newer one ("minUi"). Set once at start.
    static void setUiRevision(int revision);

signals:
    void changed();

private:
    static ThemeCheck::Result read(const QString &skinName);   // a theme checked, its values merged over Default's

    bool applyStyle(const QVariantMap &style);   // m_base + style -> m_tokens, through the checker

    QString m_name;
    QVariantMap m_info;
    QVariantMap m_base;      // the theme's checked values, before the style
    QVariantMap m_choices;   // the theme's own style choices
    QVariantMap m_style;
    QVariantMap m_tokens;
};
