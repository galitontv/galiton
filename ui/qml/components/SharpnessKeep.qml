import QtQuick
import NoNameOS

// "Keep this sharpness?" after the interface restarted sharper (Settings -> Interface sharpness).
// Shown only while that start is on trial (uiResolution.trial, main.cpp). OK keeps it; Back or 15 s
// without an answer go back to Full HD (the interface restarts again). If the UI crashes or freezes
// before OK, the next start is Full HD anyway (main.cpp). Takes every key except the volume.
FocusScope {
    id: layer

    property bool done: false
    readonly property bool active: uiResolution.trial && !done
    property int seconds: 15

    visible: active
    z: 20

    function keep() {
        countdown.stop()
        Settings.setDeviceValue("uiResolutionConfirmed", true)
        Settings.setDeviceValue("uiResolutionTrial", false)
        console.info("Interface sharpness:", uiResolution.mode, "kept")
        done = true
    }
    function undo() {
        countdown.stop()
        Settings.setDeviceValue("uiResolution", "fhd")
        Settings.setDeviceValue("uiResolutionTrial", false)
        console.info("Interface sharpness: back to Full HD")
        done = true
        Backend.restartUi()
    }

    Timer {
        id: countdown
        interval: 1000
        repeat: true
        running: layer.active
        onTriggered: {
            layer.seconds -= 1
            if (layer.seconds <= 0)
                layer.undo()
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Tokens.background
        opacity: 0.7
    }
    Rectangle {
        anchors.centerIn: parent
        width: 1000
        height: column.implicitHeight + 2 * Tokens.spaceXL
        radius: Tokens.radiusL
        color: Tokens.surfaceSolid
        border.color: Tokens.accent
        border.width: 2
        Column {
            id: column
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Tokens.spaceXL
            spacing: Tokens.spaceM
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: qsTr("Keep this sharpness?")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle
                font.weight: Tokens.weightSemibold
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: Session.sharpnessName(uiResolution.mode)
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSubtitle
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: qsTr("Going back to Full HD in %1 s.").arg(layer.seconds)
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
            // Key + label pairs in a Row, so they keep their order in Arabic
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Tokens.spaceXL
                Repeater {
                    model: [["OK", qsTr("Keep")], [qsTr("Back"), qsTr("Undo")]]
                    delegate: Row {
                        required property var modelData
                        spacing: Tokens.spaceS
                        Text {
                            text: parent.modelData[0]
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                        }
                        Text {
                            text: parent.modelData[1]
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                        }
                    }
                }
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "volumeUp" || action === "volumeDown")
            Backend.changeVolume(action === "volumeUp" ? 1 : -1)
        else if (action === "mute")
            Backend.toggleMute()
        else if (action === "ok")
            layer.keep()
        else if (action === "back")
            layer.undo()
        event.accepted = true   // nothing else while the sharpness is on trial
    }
}
