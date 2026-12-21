import QtQuick
import NoNameOS

// The store tile picture of a style package (DECISIONS "Store catalog for infobar styles, Part 2"), drawn
// on the PC only by the screen tour part "store-art" (build/tools/store_art.py) and saved as a 480x300 PNG
// for the store's catalog. The style's own colours (manifest "tile") and its name as a logo. No badge and
// no state: the UI draws the translated "Infobar" badge and the state on top of the picture.
// style: a Styles entry ({ names, tile: { background, accent } })
Rectangle {
    id: art
    property var style: ({})
    readonly property color base: style.tile && style.tile.background ? style.tile.background : Tokens.surface2
    readonly property color accent: style.tile && style.tile.accent ? style.tile.accent : Tokens.accentHi

    width: 480
    height: 300
    radius: 0   // the UI rounds the corners
    gradient: Gradient {
        GradientStop { position: 0; color: Qt.lighter(art.base, 1.35) }
        GradientStop { position: 1; color: Qt.darker(art.base, 1.35) }
    }
    // the accent glows up from the bottom, with a line of it along the lower edge
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: parent.height * 0.6
        gradient: Gradient {
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 1; color: Tokens.withAlpha(art.accent, 0.42) }
        }
    }
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 8
        color: art.accent
    }
    // a soft diagonal shine
    Rectangle {
        x: art.width * 0.62
        y: -art.height * 0.3
        width: art.width * 0.16
        height: art.height * 1.6
        rotation: 24
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 0.5; color: Tokens.withAlpha(Tokens.sheen, 0.08) }
            GradientStop { position: 1; color: "transparent" }
        }
    }
    Text {
        anchors.fill: parent
        anchors.leftMargin: 36
        anchors.rightMargin: 36
        anchors.topMargin: 70
        anchors.bottomMargin: 50
        text: art.style.names ? (art.style.names.en || "") : ""
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        fontSizeMode: Text.Fit
        minimumPixelSize: 32
        font.pixelSize: 84
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightSemibold
        color: Tokens.textPrimary
        LayoutMirroring.enabled: false
    }
    Loader {
        anchors.fill: parent
        active: art.style.id === "slate"
        sourceComponent: SlateTileArt {
            base: art.base
            accent: art.accent
            title: art.style.names ? (art.style.names.en || "") : ""
        }
    }
}
