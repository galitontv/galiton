// SECURITY-CRITICAL (runs QML from a folder): needs human review. See TestScreens.h.
#include "TestScreens.h"

#include <QDir>
#include <QFileInfo>

#include "design/SafeFile.h"
#include "logging/Log.h"

namespace {
// Where qt_add_qml_module puts our files inside the program (URI NoNameOS).
const QString modulePrefix = QStringLiteral("qrc:/qt/qml/NoNameOS/");
const QString boxFolder = QStringLiteral("/etc/enigma2/nonameos/test-screens");
}

bool TestScreens::safe(const QString &path, bool onBox, QString *why)
{
    return SafeFile::check(path, onBox, why);
}

QString TestScreens::folder(bool onBox)
{
#if NONAMEOS_TEST_SCREENS
    QString path = qEnvironmentVariable("NONAMEOS_TEST_SCREENS");
    if (path.isEmpty() && onBox)
        path = boxFolder;
    if (path.isEmpty() || !QFileInfo(path).exists())
        return {};
    QString why;
    if (!QFileInfo(path).isDir() || !safe(path, onBox, &why)) {
        qCWarning(lcApp) << "Test screens folder ignored:" << path << (why.isEmpty() ? QStringLiteral("not a folder") : why);
        return {};
    }
    return QDir(path).absolutePath();
#else
    Q_UNUSED(onBox)
    return {};
#endif
}

TestScreens::TestScreens(const QString &folder, bool onBox)
    : m_folder(folder), m_onBox(onBox)
{
    qCWarning(lcApp) << "TEST SCREENS ON: screen files in" << m_folder << "replace the built-in ones";
}

QUrl TestScreens::intercept(const QUrl &url, DataType type)
{
    if (type != QmlFile && type != JavaScriptFile)
        return url;
    const QString text = url.toString();
    if (!text.startsWith(modulePrefix))
        return url;
    const QString relative = text.mid(modulePrefix.size());
    // Only plain module paths (qml/screens/Home.qml), never "..", and only screen code
    if (relative.contains(QLatin1String("..")) || !(relative.endsWith(QLatin1String(".qml")) || relative.endsWith(QLatin1String(".js"))))
        return url;
    const QString path = m_folder + QLatin1Char('/') + relative;
    if (!QFileInfo::exists(path))
        return url;
    QString why;
    if (!safe(QFileInfo(path).absolutePath(), m_onBox, &why) || !safe(path, m_onBox, &why)) {
        if (!m_logged.contains(path)) {
            m_logged.insert(path);
            qCWarning(lcApp) << "Test screen file ignored:" << relative << why;
        }
        return url;
    }
    if (!m_logged.contains(path)) {
        m_logged.insert(path);
        qCInfo(lcApp) << "Test screen file used:" << relative;
    }
    return QUrl::fromLocalFile(path);
}
