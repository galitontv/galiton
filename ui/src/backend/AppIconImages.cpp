#include "backend/AppIconImages.h"

#include "logging/Log.h"

#include <QBuffer>
#include <QFile>
#include <QImageReader>
#include <QRegularExpression>

AppIconImages *AppIconImages::instance()
{
    // The QML engine takes ownership when main.cpp adds it
    static AppIconImages *images = new AppIconImages;
    return images;
}

QString AppIconImages::addData(const QString &id, const QByteArray &bytes)
{
    static const QRegularExpression safeId(QStringLiteral("^[A-Za-z0-9_-]{1,40}$"));
    if (!safeId.match(id).hasMatch() || bytes.isEmpty() || bytes.size() > kMaxBytes)
        return QString();
    // By content, not by name: a PNG or a JPEG only (no SVG: a name tile is shown instead)
    const bool png = bytes.startsWith("\x89PNG\r\n\x1a\n");
    const bool jpeg = bytes.startsWith("\xff\xd8\xff");
    if (!png && !jpeg)
        return QString();
    QBuffer buffer;
    buffer.setData(bytes);
    buffer.open(QIODevice::ReadOnly);
    QImageReader reader(&buffer, png ? "png" : "jpeg");
    const QSize size = reader.size();   // from the header, nothing decoded yet
    if (!size.isValid() || size.width() > kMaxSide || size.height() > kMaxSide || size.height() < kMinHeight) {
        qCInfo(lcBackend) << "App icon not used (size" << size << ")";
        return QString();
    }
    const qreal factor = qMin(kMaxUpscale, qMin(qreal(kBoxWidth) / size.width(), qreal(kBoxHeight) / size.height()));
    const QSize shown(qMax(1, qRound(size.width() * factor)), qMax(1, qRound(size.height() * factor)));
    // Shrinking is done while decoding; growing (small Enigma2 icons) once, smoothly, right after
    if (factor < 1.0)
        reader.setScaledSize(shown);
    QImage image = reader.read();
    if (image.isNull()) {
        qCInfo(lcBackend) << "App icon not used (cannot be read:" << reader.errorString() << ")";
        return QString();
    }
    if (image.size() != shown)
        image = image.scaled(shown, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    image = image.convertToFormat(QImage::Format_ARGB32_Premultiplied);
    const QColor glass = tintOf(image);
    QMutexLocker lock(&m_mutex);
    m_images.insert(id, image);
    m_tints.insert(id, glass.isValid() ? glass.name() : QString());
    return QStringLiteral("image://appicon/") + id;
}

QString AppIconImages::tint(const QString &id) const
{
    QMutexLocker lock(const_cast<QMutex *>(&m_mutex));
    return m_tints.value(id);
}

// The icon's main colour: its visible pixels averaged, the colourful ones counting more (a logo's grey
// frame or white text should not win over its colour). Then made a deep, calm shade: value 0.30-0.42,
// saturation at most 0.6, so the tile looks like tinted glass and never like a loud poster.
// About 15 000 pixels at most (the icon is already small), once per plugin.
QColor AppIconImages::tintOf(const QImage &image)
{
    double r = 0, g = 0, b = 0, weight = 0;
    for (int y = 0; y < image.height(); y += 2) {
        const QRgb *line = reinterpret_cast<const QRgb *>(image.constScanLine(y));
        for (int x = 0; x < image.width(); x += 2) {
            const QRgb px = line[x];
            const int a = qAlpha(px);
            if (a < 128)
                continue;
            const QColor c = QColor::fromRgb(qUnpremultiply(px));
            const double w = 0.15 + c.hsvSaturationF() * c.valueF();
            r += c.redF() * w;
            g += c.greenF() * w;
            b += c.blueF() * w;
            weight += w;
        }
    }
    if (weight <= 0)
        return QColor();
    const QColor avg = QColor::fromRgbF(float(r / weight), float(g / weight), float(b / weight));
    const float hue = avg.hsvHueF();
    const float sat = qMin(0.6f, avg.hsvSaturationF());
    const float val = 0.30f + 0.12f * avg.valueF();
    return QColor::fromHsvF(hue < 0 ? 0.58f : hue, hue < 0 ? 0.25f : sat, val);
}

QString AppIconImages::addFile(const QString &id, const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly) || file.size() > kMaxBytes)
        return QString();
    return addData(id, file.read(kMaxBytes + 1));
}

QString AppIconImages::addDataUrl(const QString &id, const QString &url)
{
    const int comma = url.indexOf(QLatin1Char(','));
    if (!url.startsWith(QLatin1String("data:image/")) || comma < 0 || !url.left(comma).endsWith(QLatin1String(";base64")))
        return QString();
    return addData(id, QByteArray::fromBase64(url.mid(comma + 1).toLatin1()));
}

QImage AppIconImages::requestImage(const QString &id, QSize *size, const QSize &requestedSize)
{
    QMutexLocker lock(&m_mutex);
    QImage image = m_images.value(id);
    if (size)
        *size = image.size();
    // Already at the tile's size; only a smaller request (none today) is scaled
    if (!image.isNull() && requestedSize.isValid() && requestedSize.width() > 0 && requestedSize.height() > 0
        && (requestedSize.width() < image.width() || requestedSize.height() < image.height()))
        image = image.scaled(requestedSize, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    return image;
}
