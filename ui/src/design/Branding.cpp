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

// The box's machine name (gbtrio4k, vuzero4k) from Enigma2's own /usr/lib/enigma.info
// (machinebuild='gbtrio4k'), as bridge/tools/boxfeed.py reads it. On the PC (no such file):
// NONAMEOS_MACHINE, else vuzero4k, so the tours show a list. "" when the box gives no usable name.
static QString machineName()
{
    QFile f(QStringLiteral("/usr/lib/enigma.info"));
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text))
        return qEnvironmentVariable("NONAMEOS_MACHINE", QStringLiteral("vuzero4k"));
    static const QRegularExpression line(QStringLiteral("^machinebuild=['\"]?([a-z0-9]+)['\"]?\\s*$"),
                                         QRegularExpression::MultilineOption);
    const QString name = line.match(QString::fromUtf8(f.read(64 * 1024))).captured(1);
    // Sister models that run the same image but rename themselves at install (OpenPLi's enigma-info.bb)
    if (name == QLatin1String("gbtrio4kpro"))
        return QStringLiteral("gbtrio4k");
    if (name == QLatin1String("ustym4ktwin"))
        return QStringLiteral("ustym4kpro");
    return name;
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
