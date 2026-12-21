#pragma once

#include <QColor>
#include <QString>
#include <QStringList>
#include <QVariantMap>

// Theme format version 1 and its checker (docs/DECISIONS.md "Custom themes", step B; format in
// ui/skins/README.md). A theme is data only: theme.json with a few facts about it and its "values".
// The checker keeps only values it knows, each inside a safe range; anything wrong falls back to
// the Default theme's value and is noted. A theme whose text would be hard to read is refused.
namespace ThemeCheck {

constexpr int formatVersion = 1;
constexpr qint64 maxFileSize = 64 * 1024;   // theme.json
constexpr double minContrast = 4.5;         // text against panels (WCAG AA)

struct Result {
    bool ok = false;           // false: refused, use Default (refused says why)
    QString refused;           // one line, for the log and the screen
    QVariantMap info;          // id, name, author, version, minUi, licence
    QVariantMap values;        // every value, the theme's own merged over Default's
    QVariantMap choices;       // the theme's own "Theme style" choices (only "accent"), ThemeStyle
    QStringList notes;         // values that were ignored or replaced, one line each
};

// Checks a theme already read from JSON. defaults: the Default theme's "values" (the list of known
// values and what replaces a wrong one). uiRevision: this interface's revision (0 = do not check minUi).
Result check(const QVariantMap &theme, const QVariantMap &defaults, int uiRevision);

// Reads theme.json (disk or ":/" resource) with the size limit, then check().
Result readFile(const QString &path, const QVariantMap &defaults, int uiRevision);

// Contrast ratio of two opaque colours (1 to 21).
double contrast(const QColor &a, const QColor &b);

// A colour written as #RRGGBB or #AARRGGBB (nothing else: no names, no #RGB).
bool parseColour(const QVariant &value, QColor *colour);

// The safe range of a numeric value ("text.body"); false if the value is not a number value.
bool range(const QString &group, const QString &key, double *min, double *max);

}
