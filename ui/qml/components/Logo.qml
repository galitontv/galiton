import QtQuick
import NoNameOS

// Product logo (owner, 13 Dec): the name only, from the owner's own AI-made picture: "Galit" with the
// play-triangle above the i (branding/galiton-logo-main.png), then "on" in the brand blue #7db8f3
// (galiton-logo-accent.png), the same in every skin and on the start-up pictures, which use the TV picture.
// The blue is in the picture itself, not a colour effect: effects draw nothing without a graphics chip
// (software drawing, PC tours).
// With "mark": "picture" in branding/branding.json the pictures are shown; with anything else, or if a
// picture is missing, the name is written in text from the branding file (for a future rename).
// The whole logo moves to the right in Arabic (the screens anchor it), but it always reads left-to-right.
// The pictures are much larger than they are shown; they are loaded at twice the shown height (sharp at
// every interface size, the canvas is scaled up to 2x at most; the width comes from the loaded picture:
// sourceSize.width reads 0 when only the height is set, r154). No mipmap: the Zero 4K's graphics chip
// draws mipmapped pictures of these sizes (615x240, 330x240) as colour blocks (owner's TV, 14 Dec).
Item {
    id: root

    readonly property int px: label.font.pixelSize
    readonly property bool picture: Branding.logoMark === "picture"
                                    && main.status !== Image.Error && accent.status !== Image.Error

    implicitWidth: picture ? pictureLogo.width : label.implicitWidth
    implicitHeight: label.implicitHeight

    Item {
        id: pictureLogo
        visible: root.picture
        LayoutMirroring.enabled: false
        LayoutMirroring.childrenInherit: true
        height: root.px
        width: main.width + accent.width
        y: Math.round((root.height - height) / 2)

        Image {
            id: main
            height: parent.height
            width: Math.round(height * implicitWidth / Math.max(1, implicitHeight))   // the loaded picture's own shape
            smooth: true
            sourceSize.height: Math.ceil(parent.height * 2)
            source: Branding.logoMark === "picture" ? "qrc:/branding/galiton-logo-main.png" : ""
        }
        Image {
            id: accent
            x: main.width
            height: parent.height
            width: Math.round(height * implicitWidth / Math.max(1, implicitHeight))   // the loaded picture's own shape
            smooth: true
            sourceSize.height: Math.ceil(parent.height * 2)
            source: Branding.logoMark === "picture" ? "qrc:/branding/galiton-logo-accent.png" : ""
        }
    }

    Text {
        id: label
        visible: !root.picture
        LayoutMirroring.enabled: false
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.StyledText
        text: Branding.logoMain + "<font color='" + Tokens.accentHi + "'>" + Branding.logoAccent + "</font>"
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLogo
        font.weight: Tokens.weightBold
    }
}
