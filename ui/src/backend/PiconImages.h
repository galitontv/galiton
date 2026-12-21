#pragma once

#include <QHash>
#include <QImage>
#include <QMutex>
#include <QQuickImageProvider>

// Picons sent by the bridge as pictures (PC tests: the files are on the box, not here).
// Screens show them as "image://picon/<key>"; on the box the UI reads the files directly.
class PiconImages : public QQuickImageProvider
{
public:
    PiconImages() : QQuickImageProvider(QQuickImageProvider::Image) {}

    static PiconImages *instance();
    // Stores a PNG and returns the address screens use for it, or "" if it is not a picture.
    QString add(const QString &key, const QByteArray &png);

    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override;

private:
    QMutex m_mutex;   // screens may load pictures on another thread
    QHash<QString, QImage> m_images;
};
