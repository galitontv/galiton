import QtQuick
import NoNameOS

// Thin progress bar for programmes and recordings. value goes from 0 to 1;
// it fills from the reading side, so it runs right-to-left in Arabic.
Rectangle {
    id: line

    property real value: 0
    property color fill: Tokens.live

    height: 8
    radius: height / 2
    color: Qt.rgba(Tokens.textPrimary.r, Tokens.textPrimary.g, Tokens.textPrimary.b, 0.2)

    Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: parent.width * Math.max(0, Math.min(1, line.value))
        radius: parent.radius
        color: line.fill
    }
}
