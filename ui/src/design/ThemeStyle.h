#pragma once

#include <QString>
#include <QStringList>
#include <QVariantMap>

// "Theme style" (docs/DECISIONS.md "Custom themes", step B2): a few fixed choices per profile, applied
// as a third layer over the theme (Default -> theme -> the profile's choices). No free values: each
// choice is a set of theme values chosen here, and the result passes ThemeCheck like any theme.
// A style is { setting: choice id }; a missing setting or "" means "as the theme has it".
namespace ThemeStyle {

// The settings, in the order Settings shows them.
QStringList settings();

// The choice ids of one setting, the theme's own ("") first. themeChoices: the theme's "choices" part
// (only "accent" can be given by a theme; without it the standard accents are offered).
QStringList choices(const QString &setting, const QVariantMap &themeChoices);

// The theme's own name for a choice ("" when the choice is one of ours, which Settings translates).
QString themeChoiceName(const QString &setting, const QString &id, const QVariantMap &themeChoices);

// The values the style changes, as a "values" map ({ group: { key: value } }), worked out from the
// theme's values. Unknown settings or choices are left out and noted.
QVariantMap layer(const QVariantMap &values, const QVariantMap &style, const QVariantMap &themeChoices,
                  QStringList *notes = nullptr);

// values with layer on top, group by group.
QVariantMap merged(const QVariantMap &values, const QVariantMap &layer);

// Checks a theme's "choices" part: kept choices, problems noted.
QVariantMap checkChoices(const QVariant &part, QStringList *notes);

}
