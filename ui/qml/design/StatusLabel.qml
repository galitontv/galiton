import QtQuick
import NoNameOS

// A small round label like "Up to date" or "New". tone: any colour token; strong = filled with
// the colour (dark text), else a light tint of it (coloured text). Hidden when text is empty.
Rectangle {
    id: label

    property string text: ""
    property color tone: Tokens.ok
    property bool strong: false

    visible: text !== ""
    width: caption.implicitWidth + 2 * Tokens.spaceS
    height: 40
    radius: height / 2
    color: strong ? tone : Qt.rgba(tone.r, tone.g, tone.b, 0.16)

    Text {
        id: caption
        anchors.centerIn: parent
        text: label.text
        color: label.strong ? Tokens.background : label.tone
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSmall
        font.weight: Tokens.weightMedium
    }
}
