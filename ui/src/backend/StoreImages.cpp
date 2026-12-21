#include "backend/StoreImages.h"

#include "logging/Log.h"

#include <QBuffer>
#include <QFile>
#include <QImageReader>
#include <QRegularExpression>

StoreImages *StoreImages::instance()
{
    // The QML engine takes ownership when main.cpp adds it
    static StoreImages *images = new StoreImages;
    return images;
}

QSize StoreImages::maxSize(const QString &which)
{
    if (which == QLatin1String("tile"))
        return QSize(480, 300);
    if (which == QLatin1String("preview"))
        return QSize(1280, 720);
    return QSize();
}

QString StoreImages::addData(const QString &id, const QString &which, const QByteArray &bytes, const QString &version)
{
    static const QRegularExpression safeId(QStringLiteral("^[a-z0-9][a-z0-9-]{0,31}$"));
    static const QRegularExpression safeVersion(QStringLiteral("^[A-Za-z0-9._-]{0,40}$"));
    const QSize limit = maxSize(which);
    if (!safeId.match(id).hasMatch() || !safeVersion.match(version).hasMatch() || !limit.isValid()
        || bytes.isEmpty() || bytes.size() > kMaxBytes || !bytes.startsWith("\x89PNG\r\n\x1a\n"))
        return QString();
    QBuffer buffer;
    buffer.setData(bytes);
    buffer.open(QIODevice::ReadOnly);
    QImageReader reader(&buffer, "png");
    const QSize size = reader.size();   // from the header, nothing decoded yet
    if (!size.isValid() || size.isEmpty() || size.width() > limit.width() || size.height() > limit.height()) {
        qCInfo(lcBackend) << "Store picture not used:" << id << which << "size" << size;
        return QString();
    }
    const QImage image = reader.read();
    if (image.isNull()) {
        qCInfo(lcBackend) << "Store picture not used:" << id << which << reader.errorString();
        return QString();
    }
    const QString key = id + QLatin1Char('-') + which;
    QMutexLocker lock(&m_mutex);
    m_images.insert(key, image.convertToFormat(QImage::Format_ARGB32_Premultiplied));
    return QStringLiteral("image://storeart/") + key + (version.isEmpty() ? QString() : QStringLiteral("?v=") + version);
}

QString StoreImages::addFile(const QString &id, const QString &which, const QString &path, const QString &version)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly) || file.size() > kMaxBytes)
        return QString();
    return addData(id, which, file.read(kMaxBytes + 1), version);
}

QString StoreImages::addDataUrl(const QString &id, const QString &which, const QString &url, const QString &version)
{
    const int comma = url.indexOf(QLatin1Char(','));
    if (!url.startsWith(QLatin1String("data:image/png;base64,")) || comma < 0)
        return QString();
    return addData(id, which, QByteArray::fromBase64(url.mid(comma + 1).toLatin1()), version);
}

QImage StoreImages::requestImage(const QString &id, QSize *size, const QSize &requestedSize)
{
    const QString key = id.section(QLatin1Char('?'), 0, 0);
    QMutexLocker lock(&m_mutex);
    QImage image = m_images.value(key);
    if (size)
        *size = image.size();
    if (!image.isNull() && requestedSize.isValid() && requestedSize.width() > 0 && requestedSize.height() > 0
        && (requestedSize.width() < image.width() || requestedSize.height() < image.height()))
        image = image.scaled(requestedSize, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    return image;
}
