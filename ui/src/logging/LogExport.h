#pragma once

#include <QByteArray>
#include <QList>
#include <QObject>
#include <QPair>
#include <QString>
#include <QStringList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

// "Export logs" for bug reports: one zip with the UI's log files, the bridge's log files (box
// only), a short info file and the settings, all masked again on the way out.
// Where it goes: on the box, the first USB stick or hard disk that takes the file (so a tester
// can carry it to a PC without FTP); with none, the box's own log folder. On the PC: Downloads.
// SECURITY REVIEW: everything written here leaves the box; check the masking.
class LogExport : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

public:
    explicit LogExport(QObject *parent = nullptr);

    // Writes the zip. Returns { path: full path or "" when it failed,
    // place: "storage" (USB stick or hard disk), "box" (the box itself) or "computer" (PC) }.
    Q_INVOKABLE QVariantMap exportZip(const QString &backendKind, const QString &language, const QString &skin);

    // The parts below are public so the unit tests can use them.

    // Folders of USB sticks and hard disks, best first (/media/usb, /media/hdd, then the others),
    // from the text of /proc/mounts. Only real disks (/dev/...), not read-only, not network shares.
    // With the text of /proc/partitions, a pulled drive whose mount stayed is left out too.
    static QStringList storageFolders(const QString &mountsText, const QString &partitionsText = QString());

    // The bridge's log files (oldest first, as zip entries) next to `basePath`, masked again.
    static QList<QPair<QString, QByteArray>> bridgeLogFiles(const QString &basePath);

    // Masks every line again (same rules as the log itself, plus user:pass@ in links).
    static QByteArray masked(const QByteArray &text);
};
