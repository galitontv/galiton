import QtQuick
import NoNameOS

// Settings > Channels & tuner > Your channel lists: the same piece as the wizard's Channel lists step
// (components/SetupLists.qml): show or hide a list and choose the start list. Every choice is kept at once
// for this profile; the box's own lists do not change.
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)
    signal closeScreen()

    Component.onCompleted: lists.focusFirst()

    ScreenFrame {
        anchors.fill: parent
        title: qsTr("Your channel lists")
        background: "zellige"
        hints: [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Settings")]]

        SetupLists {
            id: lists
            anchors.fill: parent
            anchors.topMargin: Tokens.spaceL
            inSettings: true
        }
    }
}
