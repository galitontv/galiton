#include "backend/PiconImages.h"

#include <QCryptographicHash>

PiconImages *PiconImages::instance()
{
    // The QML engine takes ownership when main.cpp adds it
    static PiconImages *images = new PiconImages;
    return images;
}

QString PiconImages::add(const QString &key, const QByteArray &png)
{
    QImage image;
    if (!image.loadFromData(png))
        return QString();
    // A short id from the channel reference (references can hold addresses and logins)
    const QString id = QString::fromLatin1(QCryptographicHash::hash(key.toUtf8(), QCryptographicHash::Sha1).toHex().left(16));
    QMutexLocker lock(&m_mutex);
    m_images.insert(id, image);
    return QStringLiteral("image://picon/") + id;
}

QImage PiconImages::requestImage(const QString &id, QSize *size, const QSize &requestedSize)
{
    QMutexLocker lock(&m_mutex);
    QImage image = m_images.value(id);
    if (size)
        *size = image.size();
    // Screens often ask for a height only (width 0): keep the logo's shape
    if (!image.isNull() && requestedSize.height() > 0 && requestedSize.width() <= 0)
        image = image.scaledToHeight(requestedSize.height(), Qt::SmoothTransformation);
    else if (!image.isNull() && requestedSize.width() > 0 && requestedSize.height() <= 0)
        image = image.scaledToWidth(requestedSize.width(), Qt::SmoothTransformation);
    else if (!image.isNull() && requestedSize.width() > 0 && requestedSize.height() > 0)
        image = image.scaled(requestedSize, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    return image;
}
