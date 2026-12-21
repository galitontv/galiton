import QtQuick
import NoNameOS

// The remote-button hints at the bottom of a screen: pairs of [button, what it does],
// e.g. [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Return")]]. Empty list = nothing shown.
// A colour key: ["", what it does, colour token], e.g. ["", qsTr("Remove"), Tokens.keyRed] (the key colours, never rec/ok/accent)..
Row {
    id: bar

    property var hints: []

    spacing: Tokens.spaceL

    Repeater {
        model: bar.hints
        delegate: Row {
            required property var modelData
            spacing: Tokens.spaceS
            Rectangle {
                visible: parent.modelData.length > 2
                anchors.verticalCenter: parent.verticalCenter
                width: 22
                height: 22
                radius: 6
                color: parent.modelData.length > 2 ? parent.modelData[2] : "transparent"
            }
            Text {
                visible: text !== ""
                text: parent.modelData[0]
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
            Text {
                text: parent.modelData[1]
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
        }
    }
}
