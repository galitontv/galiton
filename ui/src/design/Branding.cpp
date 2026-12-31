#include "design/Branding.h"

#include "design/JsonFile.h"
#include "logging/Log.h"

#include <QFile>
#include <QRegularExpression>

Branding::Branding(QObject *parent)
    : QObject(parent)
{
    const QVariantMap data = JsonFile::load(QStringLiteral(":/branding/branding.json"));
    const QVariantMap logo = data.value(QStringLiteral("logo")).toMap();

    m_name = data.value(QStringLiteral("name"), QStringLiteral("Galiton")).toString();
    m_logoMain = logo.value(QStringLiteral("main"), m_name).toString();
    m_logoAccent = logo.value(QStringLiteral("accent")).toString();
    m_logoMark = logo.value(QStringLiteral("mark")).toString();
    m_website = data.value(QStringLiteral("website")).toString();
    m_supportUrl = data.value(QStringLiteral("supportUrl")).toString();
    m_sourceUrl = data.value(QStringLiteral("sourceUrl")).toString();
    m_release = data.value(QStringLiteral("release")).toString().trimmed();
    m_author = data.value(QStringLiteral("author")).toString().trimmed();

    qCInfo(lcUi) << "Branding loaded:" << m_name << m_release;
}

// The box's machine name, as in build/boxes.txt, from the text of Enigma2's own /usr/lib/enigma.info.
// The "machine" line, not "machinebuild": OpenPLi renames that one on the box at the first start, for
// each version of a model (zgemmah9sse, sf8008c, gbtrio4kpro). "" when there is no usable name.
QString Branding::machineIn(const QString &info)
{
    static const QRegularExpression line(QStringLiteral("^machine=['\"]?([a-z0-9]+)['\"]?\\s*$"),
                                         QRegularExpression::MultilineOption);
    return line.match(info).captured(1);
}

// On the PC (no such file): NONAMEOS_MACHINE, else vuzero4k, so the tours show a list.
static QString machineName()
{
    QFile f(QStringLiteral("/usr/lib/enigma.info"));
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text))
        return qEnvironmentVariable("NONAMEOS_MACHINE", QStringLiteral("vuzero4k"));
    return Branding::machineIn(QString::fromUtf8(f.read(64 * 1024)));
}

QVariantMap Branding::licences() const
{
    // One list per box (build/tools/licenses.py <box>), all built into the program; each box shows its own.
    // A box without a list shows "Component list not available" rather than another box's list.
    const QString machine = machineName();
    const QString path = QStringLiteral(":/licenses/%1.json").arg(machine);
    if (machine.isEmpty() || !QFile::exists(path)) {
        qCWarning(lcUi) << "No licence list for this box:" << (machine.isEmpty() ? QStringLiteral("(unknown)") : machine);
        return {};
    }
    return JsonFile::load(path);
}
