#pragma once

#include <QHash>
#include <QImage>
#include <QMutex>
#include <QQuickImageProvider>

// The store's pictures (DECISIONS "Store catalog for infobar styles, Part 2"): each catalog item's tile
// (480x300) and preview (at most 1280x720), made on our PC, downloaded and checked by the bridge
// (store_catalog.py: signed catalog, SHA-256, PNG limits). Screens show "image://storeart/<id>-<which>".
// SECURITY-RELEVANT (human review with bridge store_catalog.py): checked again here before decoding:
// PNG only (by content), at most kMaxBytes, at most the side limits of its kind (read from the header,
// before decoding). Decoded once and kept.
class StoreImages : public QQuickImageProvider
{
public:
    StoreImages() : QQuickImageProvider(QQuickImageProvider::Image) {}

    static StoreImages *instance();

    static constexpr int kMaxBytes = 1024 * 1024;
    static QSize maxSize(const QString &which);   // "tile" 480x300, "preview" 1280x720, else invalid

    // Stores the picture; returns the address screens use, or "" when it is not usable.
    // id: a style id; which: "tile" or "preview"; version: changes the address when the picture changes
    QString addData(const QString &id, const QString &which, const QByteArray &bytes, const QString &version = {});
    // Reads a file on this box (the path the bridge gave), then as addData
    QString addFile(const QString &id, const QString &which, const QString &path, const QString &version = {});
    // A data URL from the bridge (the PC talking to a box): "data:image/png;base64,..."
    QString addDataUrl(const QString &id, const QString &which, const QString &url, const QString &version = {});

    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override;

private:
    QMutex m_mutex;   // pictures may load on another thread
    QHash<QString, QImage> m_images;
};
