import QtQuick
import NoNameOS

// Shown while Enigma2's own screen is in control (Backend.handoverScreen).
// On the box our UI is simply hidden and Enigma2 draws underneath; on the PC
// (fake backend) this draws a stand-in so the flow can be tested.
// Back (Exit in Enigma2's screen) gives control to our UI again. Place it last so it covers everything.
// Rescue (owner, 25 Nov): holding Exit for 3 s asks the box to close every Enigma2 screen the handover
// opened (a plugin that never gives the screen back); our UI comes back either way (Backend.rescueHandover).
// While Exit is held, its repeats are not passed on (one Exit per press).
FocusScope {
    id: layer

    readonly property bool active: Backend.handoverScreen !== ""
    onActiveChanged: backHold.stop()

    Timer {
        id: backHold
        interval: 3000
        onTriggered: {
            console.warn("Rescue: Exit held for 3 s during", Backend.handoverScreen)
            Backend.rescueHandover()
        }
    }

    visible: opacity > 0
    opacity: active ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Tokens.motionFast } }

    Rectangle {
        anchors.fill: parent
        visible: Backend.kind === "fake"
        color: Tokens.surfaceSolid
        border.color: Tokens.warn
        border.width: 6

        Column {
            anchors.centerIn: parent
            spacing: Tokens.spaceM
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: qsTr("Enigma2 screen: %1").arg(Backend.handoverScreen)
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textHeading
                font.weight: Tokens.weightSemibold
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: qsTr("Stand-in for the box's own screen. Press Back to return.")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
            }
        }
    }

    Keys.onReleased: (event) => {
        if (Remote.action(event.key) === "back" && !event.isAutoRepeat && backHold.running) {
            backHold.stop()
            if (Backend.kind === "fake")
                Backend.endHandover()   // PC stand-in: a short Back returns, a long one is the rescue
        }
        event.accepted = true
    }
    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "back" && event.isAutoRepeat) {
            event.accepted = true   // held: counted by backHold, not sent again
            return
        }
        if (action === "back")
            backHold.restart()
        if (action === "power") {
            Backend.setStandby(true)   // Power works over Enigma2's screens too
        } else if (Backend.kind === "fake") {
            // Back: on release (above)
        } else {
            // Enigma2's screen is in control: pass the key on. Its Exit closes the
            // screen, and the bridge then tells us to come back.
            Backend.handoverKey(action)
        }
        event.accepted = true   // nothing reaches our UI
    }
}
