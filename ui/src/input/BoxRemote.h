#pragma once

#include <QHash>
#include <QList>
#include <QObject>
#include <QSocketNotifier>
#include <QString>

// SECURITY-CRITICAL (human review): owns the Linux remote fds and EVIOCGRAB.
// Open only after the backend has asked Enigma2 to release the devices.
// Generic for every box (docs/DECISIONS.md "More box models"): it grabs every input device that has
// remote keys (OK, Exit, colour or channel keys), not only /dev/input/event0, and turns their Linux
// key codes into Qt keys with the box brand's key table (.qmap, made by make-qmap.py).
class BoxRemote : public QObject
{
    Q_OBJECT
public:
    explicit BoxRemote(QObject *parent = nullptr) : QObject(parent) {}
    ~BoxRemote() override { close(); }
    bool open();
    void close();

    // Pure helper for the scan (tested on the PC): does a device with this EV_KEY bitmap have remote
    // keys? bits = the bytes EVIOCGBIT(EV_KEY) returned.
    static bool hasRemoteKeys(const unsigned char *bits, int bytes);

signals:
    void failed();

private:
    struct Key { int qt; ushort unicode; };
    struct Device { int fd = -1; QString path; QSocketNotifier *notifier = nullptr; };
    bool loadKeys(const QString &keymap);
    bool openDevice(const QString &path, bool scanned);
    void readEvents(int fd);
    void dropDevice(int fd);
    QHash<int, Key> m_keys;
    QList<Device> m_devices;
};
