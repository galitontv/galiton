#pragma once

#include <QList>
#include <QSize>
#include <QString>

#include <functional>
#include <memory>

// HUMAN REVIEW (graphics): our UI steps aside for an Enigma2 screen on boxes without the Zero 4K's
// layer switch (GigaBlue UHD Trio 4K, Qt's own eglfs_mali). There our UI and Enigma2 share one
// picture memory (/dev/fb0, two halves); every frame Qt draws flips the shown half, and Enigma2 only
// draws in the first one, so its menu vanished at each redraw (journal 28 Nov). Before the bridge is
// asked for a handover the window is hidden (Qt draws no more frames), the picture memory is cleared
// and shown from its first half again; after the handover (or when it fails) the window comes back.
// With a sharper interface size (WQHD or a taller layer) the layer is also 1920x1080 while Enigma2's
// screen is up.
// Late frame (13 Dec, slot 3, "EPG Import refuses to open"): now and then the driver still flips to our
// last frame AFTER the clear, so the second half (our old picture) stays shown while Enigma2 draws in the
// first. A few late checks in the first moments of the handover put the first half back on screen
// (clearing only the second half; the first, Enigma2's, is never touched again).
class StepAside
{
public:
    struct Actions {
        std::function<void(bool visible)> showWindow;
        std::function<bool()> clearScreen;
        // Interface sharpness WQHD on the Trio (DECISIONS 9 Dec): Enigma2 draws for a 1920x1080 layer
        // (garbled on a bigger layer). true = make it 1920x1080 for Enigma2 (after the window is hidden, before
        // clearing), false = give our UI its own size back (before the window is shown). Optional.
        std::function<void(bool forEnigma2)> resizeLayer;
        // Late check while stepped aside: the first half shown again if the second one is shown.
        // Returns true when it had to do it. Optional.
        std::function<bool()> keepFirstHalf;
        // When the late checks run, in ms after stepping aside
        QList<int> lateChecksMs { 200, 600, 1500 };
    };

    explicit StepAside(Actions actions);

    // Wanted while a handover is asked for or open. Calling it again with the same value does nothing.
    void setWanted(bool wanted);
    bool active() const { return m_active; }

    // The box's real actions: our first window, and /dev/fb0.
    static Actions boxActions(const QString &framebuffer = QStringLiteral("/dev/fb0"));
    // Zero bytes over the whole picture memory, then show it from 0,0. A plain file (tests): cleared,
    // the pan is skipped. Returns false when the file cannot be opened or written.
    static bool clearFramebuffer(const QString &path);
    // HUMAN REVIEW (graphics): when the second half is shown, zero bytes over the second half only and show
    // the first half. -> true when it did that; false when the first half was already shown (or no layer).
    static bool keepFirstHalf(const QString &path);

    // HUMAN REVIEW (graphics): screen layer size on the Trio (interface sharpness WQHD, DECISIONS 9 Dec).
    // The layer's visible size; empty when it cannot be read (PC, plain file).
    static QSize layerSize(const QString &path = QStringLiteral("/dev/fb0"));
    // Makes the layer width x height with room for two pictures (double height), colour depth kept.
    // False when the driver refuses (an unpatched Trio driver refuses anything over 1920x1080).
    static bool setLayerSize(int width, int height, const QString &path = QStringLiteral("/dev/fb0"));

private:
    Actions m_actions;
    bool m_active = false;
    // Changes at every step aside or back, so a late check from an older handover does nothing
    std::shared_ptr<int> m_round = std::make_shared<int>(0);
};
