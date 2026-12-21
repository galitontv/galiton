import QtQuick
import NoNameOS

// Screen background. Live video shows through it when there is some (the PC's
// player, or Enigma2's picture on the box); otherwise a calm stand-in. Shades darken the bottom and the reading side so text stays
// readable on any picture (each made stronger or lighter by the theme's Tokens.shadeStrength). sideShade/lowShade/topShade: 0 (none) to 1 (full). topShade darkens the top
// band where the logo, menu and clock sit, over a channel's own logo in the picture (off unless set).
Item {
    id: backdrop

    property real sideShade: 0.7
    property real lowShade: 0.95
    property real topShade: 0
    // Where the reading-side shade starts (px from the reading edge). Home's side menu sets its width,
    // so the darkest part sits right behind the hero text, not hidden under the menu (owner, 11 Dec).
    property real sideStart: 0

    function fade(color, alpha) {
        return Qt.rgba(color.r, color.g, color.b, alpha)
    }

    // Stand-in, hidden while live video shows underneath.
    Rectangle {
        anchors.fill: parent
        visible: !Backend.videoUnder
        gradient: Gradient {
            GradientStop { position: 0; color: Tokens.surface2 }
            GradientStop { position: 1; color: Tokens.background }
        }
    }
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.3; color: "transparent" }
            GradientStop { position: 1; color: backdrop.fade(Tokens.background, Tokens.shade(backdrop.lowShade)) }
        }
    }
    Rectangle {
        anchors.fill: parent
        LayoutMirroring.enabled: false   // the gradient below is flipped by hand for Arabic
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: Language.rtl ? 1 : 0; color: backdrop.fade(Tokens.background, Tokens.shade(backdrop.sideShade)) }
            GradientStop { position: Language.rtl ? 0.22 : 0.78; color: "transparent" }
        }
    }
    // Home's side menu: the shade above stays as it is (it is part of the menu panel's look); a second
    // one starts at the menu's edge, right behind the hero text, and fades out (owner, 11 Dec).
    Rectangle {
        visible: backdrop.sideStart > 0
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        x: Language.rtl ? 0 : backdrop.sideStart
        width: parent.width - backdrop.sideStart
        LayoutMirroring.enabled: false   // flipped by hand for Arabic, like the one above
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: Language.rtl ? 1 : 0; color: backdrop.fade(Tokens.background, Tokens.shade(backdrop.sideShade * 0.6)) }
            GradientStop { position: Language.rtl ? 0.45 : 0.55; color: "transparent" }
        }
    }
    Rectangle {
        visible: backdrop.topShade > 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: Tokens.safeY + 220
        gradient: Gradient {
            GradientStop { position: 0; color: backdrop.fade(Tokens.background, Tokens.shade(backdrop.topShade)) }
            GradientStop { position: 0.55; color: backdrop.fade(Tokens.background, Tokens.shade(backdrop.topShade * 0.6)) }
            GradientStop { position: 1; color: "transparent" }
        }
    }
}
