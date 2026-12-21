#pragma once

#include <QColor>
#include <QHash>
#include <QImage>
#include <QMutex>
#include <QQuickImageProvider>

// My apps: each Enigma2 plugin's own icon (from the user's box, never bundled), decoded once and kept at
// the size the tiles show it, so moving along the row never decodes or scales a picture again.
// Screens show "image://appicon/<id>".
// SECURITY-RELEVANT (human review with bridge apps.py): the bridge only names files inside a plugin's own
// folder; here the picture is checked again before it is decoded: PNG or JPEG only (by content), at most
// kMaxBytes, at most kMaxSide pixels wide and high (read from the header, before decoding), at least
// kMinHeight high (a smaller one would look blurred: the tile shows the name instead).
class AppIconImages : public QQuickImageProvider
{
public:
    AppIconImages() : QQuickImageProvider(QQuickImageProvider::Image) {}

    static AppIconImages *instance();

    static constexpr int kMaxBytes = 256 * 1024;
    static constexpr int kMaxSide = 1024;
    static constexpr int kMinHeight = 24;
    // Icons are drawn into this box on the tile. Enigma2's usual 100x40 icons are grown at most 1.4 times
    // (140x56): twice as big looked blurry on the TV (owner, 29 Nov)
    static constexpr int kBoxWidth = 176;
    static constexpr int kBoxHeight = 88;
    static constexpr qreal kMaxUpscale = 1.4;

    // Stores the picture for id; returns the address screens use, or "" when it is not usable
    QString addData(const QString &id, const QByteArray &bytes);
    // Reads a file on this box (the path the bridge gave), then as addData
    QString addFile(const QString &id, const QString &path);
    // A data URL from the bridge (PC tests): "data:image/png;base64,..."
    QString addDataUrl(const QString &id, const QString &url);
    // The glass colour of a plugin's tile (DECISIONS "Apps screens redesign", plugin cards): the icon's
    // own main colour, darkened and softened so white text and the logo read on it. "" = no icon.
    QString tint(const QString &id) const;
    // Worked out once from the decoded icon (public for the unit test)
    static QColor tintOf(const QImage &image);

    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override;

private:
    QMutex m_mutex;   // pictures may load on another thread
    QHash<QString, QImage> m_images;
    QHash<QString, QString> m_tints;
};
