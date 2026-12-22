#include "backend/AppIconImages.h"

#include "logging/Log.h"

#include <QBuffer>
#include <QFile>
#include <QImageReader>
#include <QPainter>
#include <QPainterPath>
#include <QRegularExpression>

#include <cmath>

AppIconImages::AppIconImages() : QQuickImageProvider(QQuickImageProvider::Image)
{
    m_decoder.setMaxThreadCount(1);   // one picture at a time, so the box stays free for the TV
}

AppIconImages::~AppIconImages()
{
    m_decoder.clear();
    m_decoder.waitForDone();
}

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

namespace {
// Pictures cover the kept size (16:9; another shape keeps its own and is cropped later)
QImage decodeTile(QIODevice *device, const char *format)
{
    QImageReader reader(device, format);
    const QSize size = reader.size();
    if (size.isValid())
        reader.setScaledSize(size.scaled(AppIconImages::kTileWidth, AppIconImages::kTileHeight, Qt::KeepAspectRatioByExpanding));
    return reader.read().convertToFormat(QImage::Format_ARGB32_Premultiplied);
}

QImage decodeTile(QByteArray bytes)
{
    QBuffer buffer(&bytes);
    buffer.open(QIODevice::ReadOnly);
    return decodeTile(&buffer, bytes.startsWith("\x89PNG") ? "png" : "jpeg");
}

// The background of a plugin the pack does not know, in the style of the pack's own (branding/plugin-tiles/
// newlook): its colour made rich, a lighter glow top right and a deeper one bottom left with the colour turned a
// little each way, two thin beams of light, darker corners. Drawn once per colour, then a still picture.
QImage autoTile(const QColor &tone)
{
    const int w = AppIconImages::kTileWidth, h = AppIconImages::kTileHeight;
    const float hue = tone.hsvHueF() < 0 ? 0.58f : tone.hsvHueF();
    const float sat = qBound(0.35f, tone.hsvSaturationF() * 1.25f, 0.85f);
    const float way = hue > 0.02f && hue < 0.2f ? -1.0f : 1.0f;   // orange turns to red, not to a muddy green
    const auto shade = [&](float turn, float s, float v, int alpha = 255) {
        QColor c = QColor::fromHsvF(float(std::fmod(hue + way * turn + 1.0f, 1.0f)), qMin(1.0f, sat * s), v);
        c.setAlpha(alpha);
        return c;
    };
    QImage image(w, h, QImage::Format_ARGB32_Premultiplied);
    QPainter p(&image);
    p.setRenderHint(QPainter::Antialiasing);
    p.setPen(Qt::NoPen);
    const auto glow = [&](qreal x, qreal y, qreal r, const QColor &inner, const QColor &outer) {
        QRadialGradient g(x * w, y * h, r * w);
        g.setColorAt(0, inner);
        g.setColorAt(1, outer);
        p.fillRect(image.rect(), g);
    };
    QRadialGradient base(w * 0.42, h * 0.40, w * 0.78);
    base.setColorAt(0, shade(0, 1.0f, 0.68f));
    base.setColorAt(1, shade(0.04f, 1.15f, 0.26f));
    p.fillRect(image.rect(), base);
    glow(0.96, 0.04, 0.52, shade(-0.07f, 0.75f, 0.92f, 150), shade(-0.07f, 0.75f, 0.92f, 0));
    glow(0.03, 0.98, 0.52, shade(0.09f, 1.1f, 0.62f, 170), shade(0.09f, 1.1f, 0.62f, 0));
    const auto beam = [&](const QPolygonF &band, const QLineF &edge) {
        p.setPen(Qt::NoPen);
        p.setBrush(QColor(255, 255, 255, 12));
        p.drawPolygon(band);
        p.setPen(QPen(QColor(255, 255, 255, 60), 1.4));
        p.drawLine(edge);
    };
    beam({ { w * 0.78, 0 }, { qreal(w), 0 }, { qreal(w), h * 0.86 } }, { w * 0.78, 0, qreal(w), h * 0.86 });
    beam({ { 0, h * 0.30 }, { w * 0.27, qreal(h) }, { 0, qreal(h) } }, { 0, h * 0.30, w * 0.27, qreal(h) });
    glow(0.5, 0.5, 0.62, QColor(0, 0, 0, 0), QColor(0, 0, 0, 60));
    return image;
}

// The middle of the picture at that size, with round corners
QImage cutTile(const QImage &tile, const QSize &shape, int corner)
{
    const QSize crop = shape.scaled(tile.size(), Qt::KeepAspectRatio);
    const QImage part = tile.copy((tile.width() - crop.width()) / 2, (tile.height() - crop.height()) / 2,
                                  crop.width(), crop.height())
                            .scaled(shape, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    if (corner <= 0)
        return part;
    QImage out(shape, QImage::Format_ARGB32_Premultiplied);
    out.fill(Qt::transparent);
    QPainter painter(&out);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.setPen(Qt::NoPen);
    painter.setBrush(QBrush(part));
    painter.drawRoundedRect(QRectF(0, 0, shape.width(), shape.height()), corner, corner);
    return out;
}
}

QString AppIconImages::addPicture(const QString &kind, const QString &id, const QString &path)
{
    static const QRegularExpression safeId(QStringLiteral("^[A-Za-z0-9_-]{1,40}$"));
    QFile file(path);
    if (!safeId.match(id).hasMatch() || !file.open(QIODevice::ReadOnly) || file.size() > kMaxBytes)
        return QString();
    QByteArray bytes = file.read(kMaxBytes + 1);
    const bool png = bytes.startsWith("\x89PNG\r\n\x1a\n");
    const bool jpeg = bytes.startsWith("\xff\xd8\xff");
    if (bytes.size() > kMaxBytes || (!png && !jpeg))
        return QString();
    {
        QBuffer buffer(&bytes);
        buffer.open(QIODevice::ReadOnly);
        const QSize size = QImageReader(&buffer, png ? "png" : "jpeg").size();   // from the header, nothing decoded yet
        if (!size.isValid() || size.width() > kMaxSide || size.height() > kMaxSide || size.height() < kMinHeight) {
            qCInfo(lcBackend) << "Plugin tile not used (size" << size << ")";
            return QString();
        }
    }
    const QString key = kind + id;
    {
        QMutexLocker lock(&m_mutex);
        m_waiting.insert(key, bytes);
        m_pictures.remove(key);
        m_shaped.removeIf([&key](const auto &it) { return it.key().startsWith(key + QLatin1Char('/')); });
    }
    m_decoder.start([this, key] { picture(key); });
    return QStringLiteral("image://appicon/") + key;
}

QImage AppIconImages::picture(const QString &key)
{
    QByteArray bytes;
    {
        QMutexLocker lock(&m_mutex);
        const auto it = m_pictures.constFind(key);
        if (it != m_pictures.cend())
            return it.value();
        bytes = m_waiting.value(key);
    }
    // Not under the lock: a screen never waits for another picture (at worst one is decoded twice)
    QImage image;
    static const QRegularExpression tone(QStringLiteral("^auto-[0-9a-f]{6}$"));
    if (!bytes.isEmpty()) {
        image = decodeTile(bytes);
        if (image.isNull())
            qCInfo(lcBackend) << "Plugin tile not used (cannot be read)";
    } else if (key == QLatin1String("app-iptv") || key == QLatin1String("app-health")) {
        QFile file(QStringLiteral(":/assets/apps/") + key.mid(4) + QStringLiteral("-full.jpg"));
        if (file.open(QIODevice::ReadOnly))
            image = decodeTile(&file, "jpeg");
    } else if (tone.match(key).hasMatch()) {
        image = autoTile(QColor(QLatin1Char('#') + key.mid(5)));
    } else {
        return image;   // unknown: nothing is kept
    }
    QMutexLocker lock(&m_mutex);
    m_waiting.remove(key);
    m_pictures.insert(key, image);
    return image;
}

// "<key>/<w>x<h>/<corner>"
QImage AppIconImages::shaped(const QString &id)
{
    {
        QMutexLocker lock(&m_mutex);
        const auto it = m_shaped.constFind(id);
        if (it != m_shaped.cend())
            return it.value();
    }
    const QStringList parts = id.split(QLatin1Char('/'));
    const QImage whole = picture(parts.value(0));
    const QStringList wh = parts.value(1).split(QLatin1Char('x'));
    const QSize shape(wh.value(0).toInt(), wh.value(1).toInt());
    if (whole.isNull() || shape.width() <= 0 || shape.height() <= 0 || shape.width() > kMaxSide || shape.height() > kMaxSide)
        return whole;
    const QImage out = cutTile(whole, shape, qBound(0, parts.value(2).toInt(), 64));
    QMutexLocker lock(&m_mutex);
    if (m_shaped.size() >= kMaxShaped)
        m_shaped.clear();
    m_shaped.insert(id, out);
    return out;
}

QImage AppIconImages::requestImage(const QString &id, QSize *size, const QSize &requestedSize)
{
    for (const char *kind : { "tile-", "logo-", "app-", "auto-" }) {
        if (id.startsWith(QLatin1String(kind))) {
            const QImage out = shaped(id);
            if (size)
                *size = out.size();
            return out;
        }
    }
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
