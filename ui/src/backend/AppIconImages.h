#pragma once

#include <QColor>
#include <QHash>
#include <QImage>
#include <QMutex>
#include <QQuickImageProvider>
#include <QThreadPool>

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
    AppIconImages();
    ~AppIconImages() override;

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
    // Plugin tile pictures (DECISIONS "Plugin tile pictures: one pack"), 16:9: the finished tile, and the logo
    // alone on a see-through picture. JPEG or PNG, the same checks and size limits as an icon. The file is read
    // here, once; decoding happens on a helper thread (or at the first request, when that comes sooner) and the
    // picture stays in memory at kTileWidth x kTileHeight. They return "image://appicon/tile-<id>" and
    // ".../logo-<id>", or "" when not usable. Screens add "/<w>x<h>/<corner>" (AppFace.shaped): the middle of
    // the picture cut to the tile's shape with round corners (QML's clip is rectangular only); each shape is
    // made once and kept. Two more pictures are drawn the same way:
    //   "app-iptv", "app-health"   the backgrounds of our own apps' tiles (assets/apps, in the program)
    //   "auto-<rrggbb>"            a background in the same style for a plugin the pack does not know
    QString addTileFile(const QString &id, const QString &path) { return addPicture(QStringLiteral("tile-"), id, path); }
    QString addLogoFile(const QString &id, const QString &path) { return addPicture(QStringLiteral("logo-"), id, path); }
    static constexpr int kTileWidth = 400;
    static constexpr int kTileHeight = 225;
    // A data URL from the bridge (PC tests): "data:image/png;base64,..."
    QString addDataUrl(const QString &id, const QString &url);
    // The glass colour of a plugin's tile (DECISIONS "Apps screens redesign", plugin cards): the icon's
    // own main colour, darkened and softened so white text and the logo read on it. "" = no icon.
    QString tint(const QString &id) const;
    // Worked out once from the decoded icon (public for the unit test)
    static QColor tintOf(const QImage &image);

    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override;

private:
    QString addPicture(const QString &kind, const QString &id, const QString &path);
    // The picture at kTileWidth x kTileHeight: decoded, read from the program or drawn when it is not there yet
    QImage picture(const QString &key);
    QImage shaped(const QString &id);
    QMutex m_mutex;   // pictures may load on another thread
    QHash<QString, QImage> m_images;
    QHash<QString, QString> m_tints;
    QHash<QString, QByteArray> m_waiting;   // key -> the file's bytes, until decoded
    QHash<QString, QImage> m_pictures;      // key ("tile-<id>", "logo-<id>", "app-...", "auto-...") -> picture
    QHash<QString, QImage> m_shaped;        // the whole address -> the picture cut to that shape
    static constexpr int kMaxShaped = 600;  // a net only: a box has a few shapes per plugin
    QThreadPool m_decoder;
};
