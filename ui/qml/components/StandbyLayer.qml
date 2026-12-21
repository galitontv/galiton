import QtQuick
import NoNameOS

// Shown while the box is in standby (Backend.standby): the whole screen goes dark.
// On the box our UI holds the remote, so Enigma2 never sees Power: this layer takes
// every key, and only Power wakes the box. Place it last so it covers everything.
FocusScope {
    id: layer

    readonly property bool active: Backend.standby

    visible: opacity > 0
    opacity: active ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Tokens.motionFast } }

    Rectangle {
        anchors.fill: parent
        color: Tokens.standby
    }

    Keys.onPressed: (event) => {
        if (Remote.action(event.key) === "power")
            Backend.setStandby(false)
        event.accepted = true   // nothing reaches our UI or Enigma2
    }
}
