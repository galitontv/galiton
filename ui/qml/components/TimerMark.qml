import QtQuick
import NoNameOS

// The mark of a timer: a red dot in a ring for a recording, a bell for a reminder. Drawn here, never mirrored.
Item {
    id: mark
    property bool remind: false
    property int size: 26
    property color tone: remind ? Tokens.accentHi : Tokens.rec
    width: size
    height: size

    Rectangle {
        visible: !mark.remind
        anchors.fill: parent
        radius: width / 2
        color: "transparent"
        border.width: 2
        border.color: mark.tone
        Rectangle {
            anchors.centerIn: parent
            width: Math.round(mark.size * 0.23) * 2
            height: width
            radius: width / 2
            color: mark.tone
        }
    }
    Loader {
        anchors.fill: parent
        active: mark.remind
        sourceComponent: LineGlyph {
            name: "bell"
            color: mark.tone
            stroke: 2.4
        }
    }
}
