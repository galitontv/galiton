import QtQuick
import NoNameOS

// "Keep this picture?" after a new resolution was sent to the TV (Settings -> Picture & sound and
// the setup wizard's Picture step). The box goes back by itself (the bridge's 15 s timer, so even a
// crashed or invisible UI cannot leave a black screen); this only shows the countdown and sends
// Keep or Undo. While it shows it holds the keys: OK keeps, Back undoes, volume still works.
// Fill the screen with it; start(label) opens it, the focus goes back where it was afterwards.
Item {
    id: keep
    visible: false
    z: 9

    property int seconds: 0
    property string label: ""
    property Item returnFocus: null

    // kept: true (OK), false (Back), or the box went back by itself (expired)
    signal finished(bool kept)
    signal expired()

    function start(text) {
        label = text
        seconds = 15
        returnFocus = Window.activeFocusItem
        visible = true
        countdown.restart()
        box.forceActiveFocus()
    }
    function close() {
        countdown.stop()
        visible = false
        if (returnFocus)
            returnFocus.forceActiveFocus()
        returnFocus = null
    }
    function finish(kept) {
        close()
        if (kept) {
            Session.pictureKept = true
            Backend.keepVideoMode()
        }
        else
            Backend.revertVideoMode()
        finished(kept)
    }

    Rectangle {
        anchors.fill: parent
        color: Tokens.background
        opacity: 0.7
    }
    Rectangle {
        id: box
        anchors.centerIn: parent
        width: 1000
        height: dialogColumn.implicitHeight + 2 * Tokens.spaceXL
        radius: Tokens.radiusL
        color: Tokens.surfaceSolid
        border.color: Tokens.accent
        border.width: 2
        focus: true

        Keys.onPressed: (event) => {
            const action = Remote.action(event.key)
            if (action === "volumeUp" || action === "volumeDown" || action === "mute")
                return   // the sound can still be changed
            if (action === "ok")
                keep.finish(true)
            else if (action === "back")
                keep.finish(false)
            event.accepted = true   // nothing else while the picture is on trial
        }

        Timer {
            id: countdown
            interval: 1000
            repeat: true
            onTriggered: {
                keep.seconds -= 1
                if (keep.seconds <= 0) {
                    keep.close()
                    Backend.loadAv()   // the box has gone back by itself: show what it has now
                    keep.expired()
                }
            }
        }
        Column {
            id: dialogColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Tokens.spaceXL
            spacing: Tokens.spaceM
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: qsTr("Keep this picture?")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle
                font.weight: Tokens.weightSemibold
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: keep.label
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSubtitle
                LayoutMirroring.enabled: false
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: qsTr("Going back to the previous picture in %1 s.").arg(keep.seconds)
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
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
}
