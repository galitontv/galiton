#include "logging/LogExport.h"

#include "logging/Log.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QSysInfo>

#include <algorithm>

namespace {

quint32 crc32(const QByteArray &data)
{
    static quint32 table[256] = {};
    if (table[1] == 0) {
        for (quint32 i = 0; i < 256; ++i) {
            quint32 c = i;
            for (int k = 0; k < 8; ++k)
                c = (c & 1) ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            table[i] = c;
        }
    }
    quint32 crc = 0xFFFFFFFFu;
    for (const char byte : data)
        crc = table[(crc ^ quint8(byte)) & 0xFF] ^ (crc >> 8);
    return crc ^ 0xFFFFFFFFu;
}

void put16(QByteArray &out, quint16 v) { out.append(char(v & 0xFF)).append(char(v >> 8)); }
void put32(QByteArray &out, quint32 v) { put16(out, v & 0xFFFF); put16(out, v >> 16); }

// A plain zip file (entries stored, not compressed) that every system opens.
QByteArray makeZip(const QList<QPair<QString, QByteArray>> &files)
{
    const QDateTime now = QDateTime::currentDateTime();
    const quint16 dosTime = quint16((now.time().hour() << 11) | (now.time().minute() << 5) | (now.time().second() / 2));
    const quint16 dosDate = quint16(((now.date().year() - 1980) << 9) | (now.date().month() << 5) | now.date().day());
    QByteArray zip, directory;
    for (const auto &file : files) {
        const QByteArray name = file.first.toUtf8();
        const quint32 crc = crc32(file.second);
        const quint32 offset = quint32(zip.size());
        QByteArray header;
        put16(header, 10); put16(header, 0x0800); put16(header, 0);   // version, UTF-8 names, stored
        put16(header, dosTime); put16(header, dosDate);
        put32(header, crc); put32(header, quint32(file.second.size())); put32(header, quint32(file.second.size()));
        put16(header, quint16(name.size())); put16(header, 0);
        put32(zip, 0x04034b50); zip.append(header).append(name).append(file.second);
        put32(directory, 0x02014b50); put16(directory, 20); directory.append(header);
        put16(directory, 0); put16(directory, 0); put16(directory, 0); put32(directory, 0); put32(directory, offset);
        directory.append(name);
    }
    const quint32 directoryOffset = quint32(zip.size());
    zip.append(directory);
    put32(zip, 0x06054b50); put16(zip, 0); put16(zip, 0);
    put16(zip, quint16(files.size())); put16(zip, quint16(files.size()));
    put32(zip, quint32(directory.size())); put32(zip, directoryOffset); put16(zip, 0);
    return zip;
}

QByteArray readFile(const QString &path)
{
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
}

// Written by the bridge (bridge/NoNameOSBridge/log.py, LOG_FILE, 2 rotated copies). The UI runs on
// the same box, so it reads the file directly. Not there on the PC.
const char *const BridgeLogPath = "/tmp/nonameos-bridge.log";

bool writeZip(const QString &target, const QByteArray &zip)
{
    QSaveFile out(target);
    if (out.open(QIODevice::WriteOnly) && out.write(zip) == zip.size() && out.commit())
        return true;
    qCWarning(lcApp) << "Log export could not write" << target << ":" << out.errorString();
    return false;
}

}

LogExport::LogExport(QObject *parent)
    : QObject(parent)
{
}

QByteArray LogExport::masked(const QByteArray &text)
{
    // Logins in links first: a quote inside a password would end the link too early
    static const QRegularExpression urlLogin(QStringLiteral(R"(://[^/\s]+@)"));
    // Every web link, whole (owner's security review, 6 Dec): short Xtream links
    // host:port/<user>/<password>/<id> and tokens in paths have no fixed shape, and the server
    // name tells which provider is used. Same rule as the bridge's mask_export and the start-up log.
    static const QRegularExpression webLink(QStringLiteral(R"(\b(https?)://[^\s"'<>`]+)"),
                                            QRegularExpression::CaseInsensitiveOption);
    QStringList lines = QString::fromUtf8(text).split(u'\n');
    for (QString &line : lines) {
        line.replace(urlLogin, QStringLiteral("://***@"));
        line.replace(webLink, QStringLiteral("\\1://***"));
        line = Log::mask(line);
    }
    return lines.join(u'\n').toUtf8();
}

QStringList LogExport::storageFolders(const QString &mountsText, const QString &partitionsText)
{
    // The drives and partitions the box has now ("sda1"); none read = no check
    QStringList present;
    for (const QString &line : partitionsText.split(u'\n')) {
        const QStringList f = line.simplified().split(u' ', Qt::SkipEmptyParts);
        if (f.size() == 4 && f[0].front().isDigit())
            present.append(f[3]);
    }
    QStringList found;
    for (const QString &line : mountsText.split(u'\n')) {
        const QStringList f = line.split(u' ', Qt::SkipEmptyParts);
        if (f.size() < 4)
            continue;
        const QString device = f[0];
        QString folder = f[1];
        folder.replace(QStringLiteral("\\040"),QStringLiteral(" "));
        const QStringList options = f[3].split(u',');
        // Real disks only: network shares (/media/net, cifs, nfs), automounts and memory
        // folders have no /dev device; loop devices are disk images, not something to carry away.
        if (!device.startsWith(QStringLiteral("/dev/")) || device.startsWith(QStringLiteral("/dev/loop")))
            continue;
        // A link like /dev/disk/by-uuid/... counts as the drive it points to
        const QString real = QFileInfo(device).canonicalFilePath();
        if (!present.isEmpty() && !present.contains((real.isEmpty() ? device : real).section(u'/', -1)))
            continue;
        if (!folder.startsWith(QStringLiteral("/media/")) || folder.startsWith(QStringLiteral("/media/net/"))
            || folder.startsWith(QStringLiteral("/media/autofs/")) || options.contains(QStringLiteral("ro")))
            continue;
        if (!found.contains(folder))
            found.append(folder);
    }
    std::stable_sort(found.begin(), found.end(), [](const QString &a, const QString &b) {
        const auto rank = [](const QString &p) {
            return p == QStringLiteral("/media/usb") ? 0 : p == QStringLiteral("/media/hdd") ? 1 : 2;
        };
        return rank(a) != rank(b) ? rank(a) < rank(b) : (rank(a) == 2 && a < b);
    });
    return found;
}

QList<QPair<QString, QByteArray>> LogExport::bridgeLogFiles(const QString &basePath)
{
    QList<QPair<QString, QByteArray>> files;
    for (const QString &path : { basePath + QStringLiteral(".2"), basePath + QStringLiteral(".1"), basePath }) {
        if (QFileInfo::exists(path))
            files.append({ QFileInfo(path).fileName(), masked(readFile(path)) });
    }
    return files;
}

QVariantMap LogExport::exportZip(const QString &backendKind, const QString &language, const QString &skin)
{
    const QString logPath = Log::filePath();
    const QString stamp = QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss"));
    qCInfo(lcApp) << "Exporting logs";

    QList<QPair<QString, QByteArray>> files;
    for (const QString &path : { logPath + QStringLiteral(".1"), logPath }) {
        if (QFileInfo::exists(path))
            files.append({ QFileInfo(path).fileName(), masked(readFile(path)) });
    }
    const auto bridgeFiles = bridgeLogFiles(QString::fromLatin1(BridgeLogPath));
    files.append(bridgeFiles);
    const QString settingsPath = QFileInfo(logPath).absolutePath() + QStringLiteral("/../settings.json");
    if (QFileInfo::exists(settingsPath))
        files.append({ QStringLiteral("settings.json"), masked(readFile(settingsPath)) });
    const QString info = QStringLiteral(
        "NoNameOS UI %1\nQt %2\nSystem: %3 (%4)\nBackend: %5\nLanguage: %6\nSkin: %7\nBridge log: %8\nExported: %9\n")
        .arg(QGuiApplication::applicationVersion(), QString::fromLatin1(qVersion()), QSysInfo::prettyProductName(),
             QSysInfo::currentCpuArchitecture(), backendKind, language, skin,
             bridgeFiles.isEmpty() ? QStringLiteral("not on this device") : QStringLiteral("%1 file(s)").arg(bridgeFiles.size()),
             QDateTime::currentDateTime().toString(Qt::ISODate));
    files.prepend({ QStringLiteral("info.txt"), info.toUtf8() });
    const QByteArray zip = makeZip(files);
    const QString name = QStringLiteral("/nonameos-logs-%1.zip").arg(stamp);

    QVariantMap result { { QStringLiteral("path"), QString() }, { QStringLiteral("place"), QString() } };
    const auto done = [&](const QString &target, const QString &place) {
        qCInfo(lcApp) << "Logs exported to" << target << "(" << place << ")";
        result[QStringLiteral("path")] = QDir::toNativeSeparators(target);
        result[QStringLiteral("place")] = place;
        return result;
    };

    // Box (Linux): a USB stick or hard disk first, so the tester can carry the file to a PC.
    QFile mounts(QStringLiteral("/proc/mounts"));
    if (mounts.open(QIODevice::ReadOnly)) {
        QFile partitions(QStringLiteral("/proc/partitions"));
        const QString present = partitions.open(QIODevice::ReadOnly) ? QString::fromUtf8(partitions.readAll()) : QString();
        for (const QString &folder : storageFolders(QString::fromUtf8(mounts.readAll()), present)) {
            if (writeZip(folder + name, zip))
                return done(folder + name, QStringLiteral("storage"));
        }
        // None plugged in (or none took the file): the box's own log folder, which always exists.
        const QString target = QFileInfo(logPath).absolutePath() + name;
        if (writeZip(target, zip))
            return done(target, QStringLiteral("box"));
        return result;
    }

    // PC: the Downloads folder.
    QString dir = QStandardPaths::writableLocation(QStandardPaths::DownloadLocation);
    if (dir.isEmpty() || !QDir().mkpath(dir))
        dir = QFileInfo(logPath).absolutePath();
    if (writeZip(dir + name, zip))
        return done(dir + name, QStringLiteral("computer"));
    return result;
}
