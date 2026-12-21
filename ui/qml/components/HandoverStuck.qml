import QtQuick
import NoNameOS

// After the rescue (Exit held for 3 s during an Enigma2 screen, HandoverLayer) gave our UI back while an
// Enigma2 screen stayed open (Backend.handoverStuck; owner, 25 Nov): a note over every screen offering
// to restart Enigma2 (about a minute without a picture; refused while a recording runs or something is
// being installed: the note comes back with the reason), or "Not now".
// Takes the keys only while it shows; Power and volume still work.
FocusScope {
    id: layer

    property bool shown: false
    property string error: ""
    property bool asked: false   // Restart Enigma2 was pressed here: a refusal is ours to show
    readonly property bool active: shown && Backend.handoverScreen === "" && !Backend.standby

    visible: active
    z: 21
    onActiveChanged: if (!active) error = ""

    Connections {
        target: Backend
        function onHandoverStuck() {
            console.warn("Rescue: an Enigma2 screen stayed open; offering to restart Enigma2")
            layer.asked = false
            layer.shown = true
            buttons.current = "restart"
        }
        function onRestartFailed(error) {
            if (!layer.asked)
                return
            layer.asked = false
            layer.shown = true
            layer.error = error === "recording" ? qsTr("A recording is running. Try again when it has finished.")
                        : error === "recording soon" ? qsTr("A recording starts in the next few minutes. Try again afterwards.")
                        : error === "installing" ? qsTr("An update is being installed. Try again when it has finished.")
                        : qsTr("The box did not restart (%1).").arg(error)
        }
    }

    function press(key) {
        if (key === "restart") {
            if (Backend.restartBox("enigma2")) {
                console.info("Rescue: restarting Enigma2")
                asked = true
                shown = false
            } else {
                error = qsTr("This needs the connection to the box.")
            }
        } else {
            shown = false
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Tokens.background
        opacity: 0.7
    }

    Panel {
        anchors.centerIn: parent
        width: 1100
        height: content.implicitHeight + 2 * padding
        color: Tokens.surfaceSolid
        border.color: Tokens.warn
        border.width: 2

        Column {
            id: content
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: Tokens.spaceM

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
                text: qsTr("An Enigma2 screen did not close")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle
                font.weight: Tokens.weightSemibold
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
                text: qsTr("The plugin or screen you opened is still running behind this one. Restarting Enigma2 closes it for sure: the picture comes back in about a minute.")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                lineHeight: 1.2
            }
            Text {
                width: parent.width
                visible: layer.error !== ""
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
                text: layer.error
                color: Tokens.warn
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
            Item { width: 1; height: Tokens.spaceS }
            ButtonRow {
                id: buttons
                width: parent.width
                active: layer.activeFocus
                buttons: [{ key: "restart", label: qsTr("Restart Enigma2") },
                          { key: "later", label: qsTr("Not now") }]
                onPressed: (key) => layer.press(key)
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "volumeUp" || action === "volumeDown")
            Backend.changeVolume(action === "volumeUp" ? 1 : -1)
        else if (action === "mute")
            Backend.toggleMute()
        else if (action === "power")
            Backend.setStandby(true)
        else if (action === "back")
            layer.shown = false
        else
            buttons.handle(action)
        event.accepted = true   // nothing else while the note shows
    }
}
