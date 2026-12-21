#include "design/ThemeCheck.h"

#include "design/ThemeStyle.h"

#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QRegularExpression>
#include <cmath>

namespace ThemeCheck {

namespace {

struct Range { double min; double max; bool whole = true; };   // whole: pixels, weights, milliseconds

// Safe range of every number a theme may set. A number value of the Default theme without a range here
// is never taken from a theme (tst_themes checks that every one has a range).
const QHash<QString, Range> &ranges()
{
    static const QHash<QString, Range> table = {
        { QStringLiteral("font.light"), { 100, 900 } },
        { QStringLiteral("font.regular"), { 100, 900 } },
        { QStringLiteral("font.medium"), { 100, 900 } },
        { QStringLiteral("font.semibold"), { 100, 900 } },
        { QStringLiteral("font.bold"), { 100, 900 } },
        // Text: 16 px is the smallest readable size on a TV at 1080p; rows have fixed heights, so 120 at most
        { QStringLiteral("text.small"), { 16, 120 } },
        { QStringLiteral("text.body"), { 16, 120 } },
        { QStringLiteral("text.label"), { 16, 120 } },
        { QStringLiteral("text.subtitle"), { 16, 120 } },
        { QStringLiteral("text.logo"), { 16, 120 } },
        { QStringLiteral("text.title"), { 16, 120 } },
        { QStringLiteral("text.heading"), { 16, 120 } },
        { QStringLiteral("text.display"), { 16, 120 } },
        { QStringLiteral("space.xs"), { 0, 64 } },
        { QStringLiteral("space.s"), { 0, 64 } },
        { QStringLiteral("space.m"), { 0, 96 } },
        { QStringLiteral("space.l"), { 0, 96 } },
        { QStringLiteral("space.xl"), { 0, 128 } },
        { QStringLiteral("radius.s"), { 0, 999 } },
        { QStringLiteral("radius.m"), { 0, 999 } },
        { QStringLiteral("radius.l"), { 0, 999 } },
        { QStringLiteral("radius.pill"), { 0, 999 } },
        { QStringLiteral("radius.button"), { 0, 999 } },
        { QStringLiteral("focus.scale"), { 1.0, 1.3, false } },
        { QStringLiteral("focus.lift"), { 0, 24 } },
        { QStringLiteral("focus.ringWidth"), { 0, 12 } },
        { QStringLiteral("focus.glow"), { 0, 160 } },
        { QStringLiteral("shade.liveDim"), { 0, 1, false } },
        { QStringLiteral("shade.strength"), { 0.5, 2, false } },
        { QStringLiteral("motion.fast"), { 0, 600 } },
        { QStringLiteral("cards.homeColourLift"), { 0.5, 2.5, false } },
        { QStringLiteral("cards.homeBacklight"), { 0, 2, false } },
        { QStringLiteral("cards.homeBacklightLift"), { 0.5, 3, false } },
        { QStringLiteral("cards.homeEdge"), { 0, 0.5, false } },
    };
    return table;
}

// Text values that are a choice between a few words. Fonts: only the ones built into the app
// (theme fonts need their own security review, DECISIONS "Custom themes").
const QHash<QString, QStringList> &choices()
{
    static const QHash<QString, QStringList> table = {
        { QStringLiteral("font.family"), { QStringLiteral("Readex Pro") } },
        { QStringLiteral("cards.homeLook"), { QStringLiteral("colour"), QStringLiteral("backlit") } },
    };
    return table;
}

constexpr int maxListColours = 16;
constexpr int maxStyleGroups = 16;
constexpr int maxStyleValues = 64;

bool isComment(const QString &key) { return key.startsWith(QLatin1Char('_')); }

bool isNumber(const QVariant &v)
{
    const int t = v.typeId();
    return t == QMetaType::Int || t == QMetaType::LongLong || t == QMetaType::UInt || t == QMetaType::ULongLong
           || t == QMetaType::Double;
}

QString text(const QVariant &v, int maxLength, bool *ok)
{
    *ok = v.typeId() == QMetaType::QString && !v.toString().trimmed().isEmpty() && v.toString().size() <= maxLength;
    return *ok ? v.toString().trimmed() : QString();
}

double luminance(const QColor &c)
{
    auto channel = [](double v) { return v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4); };
    return 0.2126 * channel(c.redF()) + 0.7152 * channel(c.greenF()) + 0.0722 * channel(c.blueF());
}

QColor over(const QColor &top, const QColor &below)
{
    const double a = top.alphaF();
    return QColor::fromRgbF(top.redF() * a + below.redF() * (1 - a), top.greenF() * a + below.greenF() * (1 - a),
                            top.blueF() * a + below.blueF() * (1 - a));
}

// One value of a known group. Returns the value to use, or an invalid QVariant (keep Default's).
QVariant checkValue(const QString &name, const QVariant &given, const QVariant &fallback, QString *why)
{
    const QString group = name.section(QLatin1Char('.'), 0, 0);
    const QString key = name.section(QLatin1Char('.'), 1);
    if (fallback.typeId() == QMetaType::QVariantList) {
        const QVariantList list = given.toList();
        if (given.typeId() != QMetaType::QVariantList || list.isEmpty() || list.size() > maxListColours) {
            *why = QStringLiteral("needs a list of 1 to %1 colours").arg(maxListColours);
            return {};
        }
        for (const QVariant &item : list) {
            if (!parseColour(item, nullptr)) {
                *why = QStringLiteral("every entry must be a colour (#RRGGBB or #AARRGGBB)");
                return {};
            }
        }
        return given;
    }
    if (isNumber(fallback)) {
        double min = 0, max = 0;
        if (!range(group, key, &min, &max)) {
            *why = QStringLiteral("cannot be set by a theme");
            return {};
        }
        if (!isNumber(given) || !std::isfinite(given.toDouble())) {
            *why = QStringLiteral("must be a number");
            return {};
        }
        const double v = given.toDouble();
        if (v < min || v > max) {
            *why = QStringLiteral("must be between %1 and %2").arg(min).arg(max);
            return {};
        }
        // Whole-number values stay whole (sizes in pixels)
        if (ranges().value(name).whole && std::floor(v) != v)
            return QVariant(qlonglong(std::lround(v)));
        return given;
    }
    if (fallback.typeId() == QMetaType::QString && fallback.toString().startsWith(QLatin1Char('#'))) {
        if (!parseColour(given, nullptr)) {
            *why = QStringLiteral("must be a colour (#RRGGBB or #AARRGGBB)");
            return {};
        }
        return given;
    }
    if (fallback.typeId() == QMetaType::QString) {
        const QStringList allowed = choices().value(name);
        if (given.typeId() != QMetaType::QString || !allowed.contains(given.toString())) {
            *why = allowed.isEmpty() ? QStringLiteral("cannot be set by a theme")
                                     : QStringLiteral("must be one of: ") + allowed.join(QStringLiteral(", "));
            return {};
        }
        return given;
    }
    *why = QStringLiteral("cannot be set by a theme");
    return {};
}

// A style package's own group ("infobar.slate", ui/styles/README.md): the package has its own fallbacks,
// so only the kind of each value is checked: a colour, a number or true/false.
bool styleGroupName(const QString &name)
{
    static const QRegularExpression pattern(QStringLiteral("^[a-z]+\\.[a-z0-9][a-z0-9-]{0,39}$"));
    return pattern.match(name).hasMatch();
}

QVariantMap checkStyleGroup(const QString &group, const QVariantMap &given, QStringList *notes)
{
    static const QRegularExpression keyPattern(QStringLiteral("^[A-Za-z][A-Za-z0-9]{0,39}$"));
    QVariantMap kept;
    for (auto it = given.constBegin(); it != given.constEnd(); ++it) {
        if (isComment(it.key()))
            continue;
        const QVariant &v = it.value();
        const bool good = keyPattern.match(it.key()).hasMatch()
                          && (parseColour(v, nullptr) || v.typeId() == QMetaType::Bool
                              || (isNumber(v) && std::isfinite(v.toDouble()) && std::abs(v.toDouble()) <= 10000));
        if (!good) {
            notes->append(group + QLatin1Char('.') + it.key() + QStringLiteral(": must be a colour, a number or true/false; ignored"));
            continue;
        }
        if (kept.size() >= maxStyleValues) {
            notes->append(group + QStringLiteral(": more than %1 values; the rest ignored").arg(maxStyleValues));
            break;
        }
        kept.insert(it.key(), v);
    }
    return kept;
}

// The "values" part: every known value, the theme's own (when right) over Default's.
QVariantMap checkValues(const QVariantMap &given, const QVariantMap &defaults, QStringList *notes)
{
    QVariantMap values = defaults;
    int styleGroups = 0;
    for (auto g = given.constBegin(); g != given.constEnd(); ++g) {
        const QString group = g.key();
        if (isComment(group))
            continue;
        if (!defaults.contains(group)) {
            if (styleGroupName(group) && g.value().typeId() == QMetaType::QVariantMap) {
                if (++styleGroups > maxStyleGroups) {
                    notes->append(group + QStringLiteral(": more than %1 style groups; ignored").arg(maxStyleGroups));
                    continue;
                }
                values.insert(group, checkStyleGroup(group, g.value().toMap(), notes));
            } else {
                notes->append(group + QStringLiteral(": unknown group, ignored"));
            }
            continue;
        }
        if (g.value().typeId() != QMetaType::QVariantMap) {
            notes->append(group + QStringLiteral(": must be a group of values; Default used"));
            continue;
        }
        QVariantMap merged = defaults.value(group).toMap();
        const QVariantMap over = g.value().toMap();
        for (auto v = over.constBegin(); v != over.constEnd(); ++v) {
            if (isComment(v.key()))
                continue;
            const QString name = group + QLatin1Char('.') + v.key();
            if (!merged.contains(v.key())) {
                notes->append(name + QStringLiteral(": unknown value, ignored"));
                continue;
            }
            QString why;
            const QVariant checked = checkValue(name, v.value(), merged.value(v.key()), &why);
            if (!checked.isValid()) {
                notes->append(name + QStringLiteral(": ") + why + QStringLiteral("; Default used"));
                continue;
            }
            merged.insert(v.key(), checked);
        }
        values.insert(group, merged);
    }
    return values;
}

// Text must stay readable on every panel, with the worst picture behind see-through panels:
// white behind a dark theme, black behind a light one. Empty = readable.
QString readability(const QVariantMap &values)
{
    const QVariantMap colours = values.value(QStringLiteral("colors")).toMap();
    auto colour = [&colours](const char *key) {
        QColor c;
        parseColour(colours.value(QLatin1String(key)), &c);
        return c;
    };
    const QColor textPrimary = colour("textPrimary");
    const QColor background = colour("background");
    const bool dark = luminance(over(background, Qt::black)) < luminance(over(textPrimary, Qt::black));
    const QColor behind = dark ? QColor(Qt::white) : QColor(Qt::black);
    for (const char *panel : { "surface", "surfaceSolid", "surface2", "background" }) {
        const QColor plate = over(colour(panel), behind);
        for (const char *ink : { "textPrimary", "textSecondary" }) {
            const double ratio = contrast(over(colour(ink), plate), plate);
            if (ratio < minContrast) {
                return QStringLiteral("%1 on %2 is hard to read (contrast %3:1, needs %4:1)")
                    .arg(QLatin1String(ink), QLatin1String(panel)).arg(ratio, 0, 'f', 1).arg(minContrast, 0, 'f', 1);
            }
        }
    }
    return {};
}

}

bool parseColour(const QVariant &value, QColor *colour)
{
    static const QRegularExpression pattern(QStringLiteral("^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"));
    if (value.typeId() != QMetaType::QString || !pattern.match(value.toString()).hasMatch())
        return false;
    if (colour)
        *colour = QColor::fromString(value.toString());   // #AARRGGBB: alpha first, as QML reads it
    return true;
}

bool range(const QString &group, const QString &key, double *min, double *max)
{
    const auto it = ranges().constFind(group + QLatin1Char('.') + key);
    if (it == ranges().constEnd())
        return false;
    *min = it->min;
    *max = it->max;
    return true;
}

double contrast(const QColor &a, const QColor &b)
{
    const double la = luminance(a), lb = luminance(b);
    return (std::max(la, lb) + 0.05) / (std::min(la, lb) + 0.05);
}

Result check(const QVariantMap &theme, const QVariantMap &defaults, int uiRevision)
{
    Result r;
    auto refuse = [&r](const QString &why) {
        r.ok = false;
        r.refused = why;
        r.values.clear();
        return r;
    };
    if (theme.value(QStringLiteral("format")).toInt() != formatVersion || !isNumber(theme.value(QStringLiteral("format"))))
        return refuse(QStringLiteral("unknown theme format (this interface reads format %1)").arg(formatVersion));
    static const QRegularExpression idPattern(QStringLiteral("^[a-z0-9][a-z0-9-]{0,39}$"));
    const QString id = theme.value(QStringLiteral("id")).toString();
    if (theme.value(QStringLiteral("id")).typeId() != QMetaType::QString || !idPattern.match(id).hasMatch())
        return refuse(QStringLiteral("id must be 1 to 40 lowercase letters, digits and '-'"));
    bool good = false;
    const QString name = text(theme.value(QStringLiteral("name")), 60, &good);
    if (!good)
        return refuse(QStringLiteral("name must be text of 1 to 60 characters"));
    r.info.insert(QStringLiteral("id"), id);
    r.info.insert(QStringLiteral("name"), name);

    // Facts about the theme that are not required: a wrong one is left out and noted
    const struct { const char *key; int max; } facts[] = { { "author", 80 }, { "version", 20 }, { "licence", 80 } };
    for (const auto &fact : facts) {
        const QVariant v = theme.value(QLatin1String(fact.key));
        const QString t = text(v, fact.max, &good);
        if (good)
            r.info.insert(QLatin1String(fact.key), t);
        else
            r.notes.append(QLatin1String(fact.key) + (v.isValid() ? QStringLiteral(": must be text of up to %1 characters; left out").arg(fact.max)
                                                                   : QStringLiteral(": missing")));
    }
    const QVariant minUiValue = theme.value(QStringLiteral("minUi"));
    if (minUiValue.isValid()) {
        if (!isNumber(minUiValue) || minUiValue.toDouble() < 0 || minUiValue.toDouble() > 1e6)
            return refuse(QStringLiteral("minUi must be an interface revision number"));
        const int minUi = minUiValue.toInt();
        r.info.insert(QStringLiteral("minUi"), minUi);
        if (uiRevision > 0 && minUi > uiRevision)
            return refuse(QStringLiteral("needs interface r%1 or newer").arg(minUi));
    }

    // Parts of a theme. Format 1 has "values" and "choices" (Theme style, ThemeStyle); a later part (pictures, layouts) gets its own
    // checker here. Parts this interface does not know are ignored, so newer themes still load.
    const QVariant values = theme.value(QStringLiteral("values"));
    if (values.typeId() != QMetaType::QVariantMap)
        return refuse(QStringLiteral("no \"values\" group"));
    static const QStringList facts1 = { QStringLiteral("format"), QStringLiteral("id"), QStringLiteral("name"),
                                        QStringLiteral("author"), QStringLiteral("version"), QStringLiteral("licence"),
                                        QStringLiteral("minUi"), QStringLiteral("values"), QStringLiteral("choices") };
    for (auto it = theme.constBegin(); it != theme.constEnd(); ++it) {
        if (!facts1.contains(it.key()) && !isComment(it.key()))
            r.notes.append(it.key() + (it.key() == QLatin1String("layouts") ? QStringLiteral(": layouts are not supported yet, ignored")
                                                                             : QStringLiteral(": unknown part, ignored")));
    }
    r.values = checkValues(values.toMap(), defaults, &r.notes);
    r.choices = ThemeStyle::checkChoices(theme.value(QStringLiteral("choices")), &r.notes);

    const QString unreadable = readability(r.values);
    if (!unreadable.isEmpty())
        return refuse(unreadable);
    r.ok = true;
    return r;
}

Result readFile(const QString &path, const QVariantMap &defaults, int uiRevision)
{
    Result r;
    QFile file(path);
    if (!QFileInfo(path).isFile() || !file.open(QIODevice::ReadOnly)) {
        r.refused = QStringLiteral("theme.json cannot be read");
        return r;
    }
    if (file.size() > maxFileSize) {
        r.refused = QStringLiteral("theme.json is larger than %1 KB").arg(maxFileSize / 1024);
        return r;
    }
    QJsonParseError error;
    const QJsonDocument doc = QJsonDocument::fromJson(file.read(maxFileSize + 1), &error);
    if (error.error != QJsonParseError::NoError || !doc.isObject()) {
        r.refused = QStringLiteral("theme.json is not valid JSON (at character %1)").arg(error.offset);
        return r;
    }
    return check(doc.object().toVariantMap(), defaults, uiRevision);
}

}
