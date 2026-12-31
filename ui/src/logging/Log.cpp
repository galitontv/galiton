#include "logging/Log.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QMutex>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QTextStream>

#include <cstdio>

Q_LOGGING_CATEGORY(lcApp, "nonameos.app")
Q_LOGGING_CATEGORY(lcUi, "nonameos.ui")
Q_LOGGING_CATEGORY(lcBackend, "nonameos.backend")
Q_LOGGING_CATEGORY(lcPlayer, "nonameos.player")
Q_LOGGING_CATEGORY(lcPerf, "nonameos.perf")

namespace {

constexpr qint64 kMaxFileSize = 1024 * 1024; // rotate after 1 MB

QMutex s_mutex;
QFile s_file;

QString levelName(QtMsgType type)
{
    switch (type) {
    case QtDebugMsg: return QStringLiteral("DEBUG");
    case QtInfoMsg: return QStringLiteral("INFO ");
    case QtWarningMsg: return QStringLiteral("WARN ");
    case QtCriticalMsg: return QStringLiteral("ERROR");
    case QtFatalMsg: return QStringLiteral("FATAL");
    }
    return QStringLiteral("?????");
}

void rotateIfNeeded()
{
    if (s_file.size() < kMaxFileSize)
        return;
    const QString path = s_file.fileName();
    s_file.close();
    QFile::remove(path + QStringLiteral(".1"));
    QFile::rename(path, path + QStringLiteral(".1"));
    if (!s_file.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text))
        fputs("Log rotation failed, file logging stopped\n", stderr);
}

void handler(QtMsgType type, const QMessageLogContext &context, const QString &message)
{
    const QString category = context.category ? QString::fromLatin1(context.category) : QStringLiteral("default");
    const QString line = QStringLiteral("%1 %2 [%3] %4\n")
                             .arg(QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss.zzz")),
                                  levelName(type), category, Log::mask(message));

    QMutexLocker locker(&s_mutex);
    const QByteArray utf8 = line.toUtf8();
    fputs(utf8.constData(), stderr);
    fflush(stderr);
    if (s_file.isOpen()) {
        s_file.write(utf8);
        s_file.flush();
        rotateIfNeeded();
    }
}

void applyLevel()
{
    const QString level = qEnvironmentVariable("NONAMEOS_LOG_LEVEL", QStringLiteral("debug")).toLower();
    QString rules;
    if (level == QLatin1String("info"))
        rules = QStringLiteral("nonameos.*.debug=false");
    else if (level == QLatin1String("warning"))
        rules = QStringLiteral("nonameos.*.debug=false\nnonameos.*.info=false");
    else if (level == QLatin1String("critical"))
        rules = QStringLiteral("nonameos.*.debug=false\nnonameos.*.info=false\nnonameos.*.warning=false");
    else
        rules = QStringLiteral("nonameos.*.debug=true");
    QLoggingCategory::setFilterRules(rules);
}

}

namespace Log {

void init()
{
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation) + QStringLiteral("/logs");
    QDir().mkpath(dir);
    s_file.setFileName(dir + QStringLiteral("/nonameos-ui.log"));
    if (!s_file.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text))
        fputs("Cannot open log file, logging to console only\n", stderr);

    applyLevel();
    qInstallMessageHandler(handler);
}

QString filePath()
{
    return s_file.fileName();
}

// SECURITY-CRITICAL (human review): the same patterns as the bridge's log.py and nonameos-startlog
// (explained there), all three tested with bridge/tests/mask_cases.json. The plain word "key" is not in
// this list: the UI logs remote keys and setting names.
static QList<std::pair<QRegularExpression, QString>> secretRules()
{
    const QString pass = QStringLiteral("password|passwd|passphrase|pass|pwd");
    const QString keys = pass + QStringLiteral("|psk|token|secret|api[_-]?key|auth|authorization|username|user");
    const QString sep = QStringLiteral(R"re((?:\\*["']\s*(?:[:=]+>?|,)|\s*[:=]+>?)\s*)re");
    const QString ch = QStringLiteral(R"re((?:[^\s"',;&}]|["',;&}](?=[^\s"',;&}])(?!(?:amp;)?[\w.-]+["']?\s*[:=])))re");
    const QString bare = QStringLiteral(R"re((?![bu]?\\*["']))re") + ch + u'+';
    const QString name = QStringLiteral("(?im)((?:") + keys + u')' + sep;
    const std::pair<QString, QString> rules[] = {
        { QStringLiteral(R"re((?i)(://)[^/\s]+@)re"), QStringLiteral("\\1***@") },
        { QStringLiteral("(?i)(authorization") + sep + QStringLiteral(R"re()(?![bu]?\\*["'])[^\s][^\n]*)re"), QStringLiteral("\\1***") },
        { name + QStringLiteral(R"re([bu]?)(\\+["'])(?!\2)[^\n]*?((?<!\\)\2|$))re"), QStringLiteral("\\1\\2***\\3") },
        { name + QStringLiteral(R"re([bu]?)(["'])(?:\\.|(?!\2)[^\\\n]|\2(?=\w))+\2)re"), QStringLiteral("\\1\\2***\\2") },
        { name + QStringLiteral(R"re([bu]?)(["'])(?!\2|\*\*\*\2)[^\n]+)re"), QStringLiteral("\\1\\2***") },
        { QStringLiteral("(?i)((?:") + pass + u')' + sep + u')' + bare
              + QStringLiteral(R"re((?:[ \t]+(?!["']?[\w.-]+["']?\s*[:=]))re") + ch + QStringLiteral("+)*"), QStringLiteral("\\1***") },
        { name + u')' + bare, QStringLiteral("\\1***") },
    };
    QList<std::pair<QRegularExpression, QString>> out;
    for (const auto &[pattern, replacement] : rules) {
        out.append({ QRegularExpression(pattern, QRegularExpression::UseUnicodePropertiesOption), replacement });
        Q_ASSERT_X(out.last().first.isValid(), "Log::mask", qPrintable(out.last().first.errorString()));
    }
    return out;
}

QString mask(const QString &text)
{
    static const QList<std::pair<QRegularExpression, QString>> secrets = secretRules();
    // IPTV logins inside links (same masks as the bridge's log.py): Xtream stream paths
    // /live/<user>/<password>/, and stream links inside Enigma2 references (http%3a//...)
    static const QRegularExpression xtreamPath(QStringLiteral(R"((/(?:live|movie|series|timeshift)/)[^/\s]+/[^/\s]+/)"),
                                               QRegularExpression::CaseInsensitiveOption);
    static const QRegularExpression refLink(QStringLiteral(R"((%3a//)[^:\s\"]+)"), QRegularExpression::CaseInsensitiveOption);
    // The start line of the Wi-Fi inside some Vu+ boxes; Enigma2 hides it itself only without a space in it
    static const QRegularExpression wifiKey(QStringLiteral(R"re((wl-config\.sh .*? -k ").*)re"));
    QString result = text;
    // Every name in the rules holds one of these words: other lines skip the slower rules (the login rule,
    // the first one, needs "://")
    static const QRegularExpression hint(QStringLiteral("pass|pwd|psk|token|secret|key|auth|user|://"),
                                         QRegularExpression::CaseInsensitiveOption);
    if (text.contains(hint)) {
        for (const auto &[pattern, replacement] : secrets)
            result.replace(pattern, replacement);
    }
    result.replace(xtreamPath, QStringLiteral("\\1***/***/"));
    result.replace(refLink, QStringLiteral("\\1***"));
    result.replace(wifiKey, QStringLiteral("\\1***"));
    return result;
}

}
