#include "design/ThemeStyle.h"

#include "design/ThemeCheck.h"

#include <QColor>
#include <QRegularExpression>
#include <cmath>

namespace ThemeStyle {

namespace {

struct Accent { const char *id; const char *accent; const char *accentHi; };

// Standard accents: dark enough for white text on them, light enough (accentHi) for text on panels
const Accent standardAccents[] = {
    { "blue", "#2f7fd6", "#7db8f3" },
    { "teal", "#1f8f84", "#6fd6c8" },
    { "violet", "#6b55c9", "#b4a3f2" },
    { "rose", "#c2456a", "#f29bb8" },
    { "amber", "#a8721f", "#f2c27d" },
    { "green", "#2f8f5a", "#7fdca6" },
};
constexpr int maxThemeAccents = 6;

QVariantMap group(const QVariantMap &values, const char *name) { return values.value(QLatin1String(name)).toMap(); }

double number(const QVariantMap &values, const char *g, const char *key)
{
    return group(values, g).value(QLatin1String(key)).toDouble();
}

// A value kept inside its safe range (ThemeCheck), so a big theme value times 1.2 never falls back to Default
QVariant clamped(const char *g, const char *key, double v, bool whole)
{
    double min = 0, max = 0;
    if (ThemeCheck::range(QLatin1String(g), QLatin1String(key), &min, &max))
        v = std::clamp(v, min, max);
    return whole ? QVariant(qlonglong(std::lround(v))) : QVariant(v);
}

QString withAlpha(const QString &colour, double alpha)
{
    QColor c;
    if (!ThemeCheck::parseColour(colour, &c))
        return {};
    return QStringLiteral("#%1%2").arg(qRound(alpha * 255), 2, 16, QLatin1Char('0')).arg(colour.right(6)).toLower();
}

QVariantList accentList(const QVariantMap &themeChoices)
{
    const QVariantList own = themeChoices.value(QStringLiteral("accent")).toList();
    if (!own.isEmpty())
        return own;
    QVariantList list;
    for (const Accent &a : standardAccents)
        list.append(QVariantMap{ { "id", a.id }, { "accent", a.accent }, { "accentHi", a.accentHi } });
    return list;
}

void put(QVariantMap *layer, const char *g, const char *key, const QVariant &v)
{
    QVariantMap m = layer->value(QLatin1String(g)).toMap();
    m.insert(QLatin1String(key), v);
    layer->insert(QLatin1String(g), m);
}

}

QStringList settings()
{
    return { QStringLiteral("accent"), QStringLiteral("corners"), QStringLiteral("textSize"), QStringLiteral("focus"),
             QStringLiteral("motion"), QStringLiteral("shade"), QStringLiteral("panels") };
}

QStringList choices(const QString &setting, const QVariantMap &themeChoices)
{
    QStringList ids = { QString() };
    if (setting == QLatin1String("accent")) {
        for (const QVariant &a : accentList(themeChoices))
            ids.append(a.toMap().value(QStringLiteral("id")).toString());
    } else if (setting == QLatin1String("corners")) {
        ids << QStringLiteral("round") << QStringLiteral("soft") << QStringLiteral("square");
    } else if (setting == QLatin1String("textSize")) {
        ids << QStringLiteral("large") << QStringLiteral("xlarge");
    } else if (setting == QLatin1String("focus")) {
        ids << QStringLiteral("liftGlow") << QStringLiteral("ring") << QStringLiteral("ringGrow");
    } else if (setting == QLatin1String("motion")) {
        ids << QStringLiteral("calm") << QStringLiteral("off");
    } else if (setting == QLatin1String("shade")) {
        ids << QStringLiteral("light") << QStringLiteral("medium") << QStringLiteral("strong");
    } else if (setting == QLatin1String("panels")) {
        ids << QStringLiteral("clear") << QStringLiteral("medium") << QStringLiteral("solid");
    } else {
        return {};
    }
    return ids;
}

QString themeChoiceName(const QString &setting, const QString &id, const QVariantMap &themeChoices)
{
    if (setting != QLatin1String("accent"))
        return {};
    for (const QVariant &a : themeChoices.value(QStringLiteral("accent")).toList()) {
        const QVariantMap m = a.toMap();
        if (m.value(QStringLiteral("id")).toString() == id)
            return m.value(QStringLiteral("name")).toString();
    }
    return {};
}

QVariantMap layer(const QVariantMap &values, const QVariantMap &style, const QVariantMap &themeChoices, QStringList *notes)
{
    QVariantMap out;
    for (auto it = style.constBegin(); it != style.constEnd(); ++it) {
        const QString setting = it.key();
        const QString id = it.value().toString();
        if (id.isEmpty())
            continue;   // as the theme has it
        if (!choices(setting, themeChoices).contains(id)) {
            if (notes)
                notes->append(QStringLiteral("style %1: unknown choice \"%2\", theme's own used").arg(setting, id));
            continue;
        }
        if (setting == QLatin1String("accent")) {
            for (const QVariant &a : accentList(themeChoices)) {
                const QVariantMap m = a.toMap();
                if (m.value(QStringLiteral("id")).toString() != id)
                    continue;
                put(&out, "colors", "accent", m.value(QStringLiteral("accent")));
                put(&out, "colors", "accentHi", m.value(QStringLiteral("accentHi")));
                put(&out, "colors", "focusGlow", withAlpha(m.value(QStringLiteral("accentHi")).toString(), 0x4d / 255.0));
            }
        } else if (setting == QLatin1String("corners")) {
            const int s = id == QLatin1String("round") ? 16 : id == QLatin1String("soft") ? 8 : 0;
            const int m = id == QLatin1String("round") ? 22 : id == QLatin1String("soft") ? 10 : 0;
            const int l = id == QLatin1String("round") ? 32 : id == QLatin1String("soft") ? 14 : 0;
            const int button = id == QLatin1String("round") ? 999 : id == QLatin1String("soft") ? 14 : 0;
            put(&out, "radius", "s", s);
            put(&out, "radius", "m", m);
            put(&out, "radius", "l", l);
            put(&out, "radius", "button", button);
        } else if (setting == QLatin1String("textSize")) {
            const double factor = id == QLatin1String("large") ? 1.1 : 1.2;
            const QVariantMap text = group(values, "text");
            for (auto t = text.constBegin(); t != text.constEnd(); ++t) {
                if (!t.key().startsWith(QLatin1Char('_')))
                    put(&out, "text", qPrintable(t.key()), clamped("text", qPrintable(t.key()), t.value().toDouble() * factor, true));
            }
        } else if (setting == QLatin1String("focus")) {
            const bool lift = id == QLatin1String("liftGlow");
            put(&out, "focus", "scale", id == QLatin1String("ring") ? 1.0 : 1.07);
            put(&out, "focus", "lift", lift ? 6 : 0);
            put(&out, "focus", "glow", lift ? 90 : 0);
            if (!lift)   // without lift and glow the ring is the only sign of focus: never thinner than 4 px
                put(&out, "focus", "ringWidth", clamped("focus", "ringWidth", std::max(4.0, number(values, "focus", "ringWidth")), true));
        } else if (setting == QLatin1String("motion")) {
            put(&out, "motion", "fast", id == QLatin1String("off") ? QVariant(0)
                                                                    : clamped("motion", "fast", number(values, "motion", "fast") * 2, true));
        } else if (setting == QLatin1String("shade")) {
            put(&out, "shade", "strength", id == QLatin1String("light") ? 0.75 : id == QLatin1String("medium") ? 1.0 : 1.35);
        } else if (setting == QLatin1String("panels")) {
            const double alpha = id == QLatin1String("clear") ? 0.80 : id == QLatin1String("medium") ? 0.90 : 1.0;
            put(&out, "colors", "surface", withAlpha(group(values, "colors").value(QStringLiteral("surface")).toString(), alpha));
        }
    }
    return out;
}

QVariantMap merged(const QVariantMap &values, const QVariantMap &layer)
{
    QVariantMap out = values;
    for (auto g = layer.constBegin(); g != layer.constEnd(); ++g) {
        QVariantMap m = out.value(g.key()).toMap();
        const QVariantMap over = g.value().toMap();
        for (auto v = over.constBegin(); v != over.constEnd(); ++v)
            m.insert(v.key(), v.value());
        out.insert(g.key(), m);
    }
    return out;
}

QVariantMap checkChoices(const QVariant &part, QStringList *notes)
{
    QVariantMap kept;
    if (!part.isValid())
        return kept;
    if (part.typeId() != QMetaType::QVariantMap) {
        notes->append(QStringLiteral("choices: must be a group; standard choices used"));
        return kept;
    }
    const QVariantMap m = part.toMap();
    for (auto it = m.constBegin(); it != m.constEnd(); ++it) {
        if (it.key().startsWith(QLatin1Char('_')))
            continue;
        if (it.key() != QLatin1String("accent")) {
            notes->append(QStringLiteral("choices.%1: only \"accent\" can be given by a theme; ignored").arg(it.key()));
            continue;
        }
        static const QRegularExpression idPattern(QStringLiteral("^[a-z0-9][a-z0-9-]{0,23}$"));
        QVariantList accents;
        QStringList seen;
        for (const QVariant &v : it.value().toList()) {
            const QVariantMap a = v.toMap();
            const QString id = a.value(QStringLiteral("id")).toString();
            const QString name = a.value(QStringLiteral("name")).toString();
            if (!idPattern.match(id).hasMatch() || seen.contains(id) || name.size() > 30
                || !ThemeCheck::parseColour(a.value(QStringLiteral("accent")), nullptr)
                || !ThemeCheck::parseColour(a.value(QStringLiteral("accentHi")), nullptr)) {
                notes->append(QStringLiteral("choices.accent: an entry needs an id, two colours (accent, accentHi) and a name up to 30 characters; left out"));
                continue;
            }
            if (accents.size() >= maxThemeAccents) {
                notes->append(QStringLiteral("choices.accent: more than %1 accents; the rest left out").arg(maxThemeAccents));
                break;
            }
            seen.append(id);
            accents.append(QVariantMap{ { "id", id }, { "name", name.trimmed() }, { "accent", a.value(QStringLiteral("accent")) },
                                        { "accentHi", a.value(QStringLiteral("accentHi")) } });
        }
        if (!accents.isEmpty())
            kept.insert(QStringLiteral("accent"), accents);
    }
    return kept;
}

}
