import QtQuick
import NoNameOS

// Safe resolution (docs/DECISIONS.md "Safe resolution", 22 Nov), over every screen:
// - Safe start: the screen gave no list of its modes and the saved resolution is above 1080p, so the
//   box started at 1080p (bridge av.py). Offer: "Switch to 2160p" (a normal 15 s trial: Keep, or it
//   goes back to 1080p by itself) or "Not now". The saved setting is not touched until Keep.
// - Rescue key: 0 five times quickly (Remote.rescueRequested) sets 720p and saves it; a short note.
// Takes the keys only while the offer or the trial shows; the volume still works.
FocusScope {
    id: layer

    readonly property var safe: Backend.avSettings.safeStart || null
    property bool dismissed: false
    property bool trying: false
    property int seconds: 15
    // Not over standby or an Enigma2 screen (handover): those have the remote then
    readonly property bool free: !Backend.standby && Backend.handoverScreen === ""
    readonly property bool offering: safe !== null && !dismissed && !trying && !Backend.avSettings.preview && free
    readonly property bool active: offering || trying

    visible: active || rescueNote.visible
    z: 21

    Component.onCompleted: {
        Backend.loadAv()   // the box may have started safe before this UI
        if (active)        // already known at start: take the focus once the window is ready
            Qt.callLater(() => layer.forceActiveFocus())
    }
    // A screen that opens takes the focus; while the offer or the trial shows, take it back
    onActiveFocusChanged: if (active && free && !activeFocus) Qt.callLater(() => { if (layer.active && layer.free) layer.forceActiveFocus() })
    Connections {
        target: Backend
        function onAvChanged() {
            if (!Backend.avSettings.safeStart)
                layer.dismissed = false   // a later safe start offers again
            if (layer.trying && !Backend.avSettings.preview)
                layer.trying = false      // kept, undone or ran out: the box decided
        }
    }
    Connections {
        target: Remote
        function onRescueRequested() {
            if (Backend.rescueVideoMode()) {
                layer.trying = false
                rescueNote.show()
            }
        }
    }

    function press(key) {
        if (key === "switch") {
            if (Backend.previewVideoMode(safe.savedMode, safe.savedRate)) {
                seconds = 15
                trying = true
            }
        } else {
            dismissed = true
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: layer.trying
        onTriggered: {
            if (layer.seconds > 0)
                layer.seconds -= 1
            else
                Backend.loadAv()   // the box goes back by itself; ask what it shows now
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: layer.active
        color: Tokens.background
        opacity: 0.7
    }

    Panel {
        anchors.centerIn: parent
        visible: layer.active
        width: 1100
        height: content.implicitHeight + 2 * padding
        color: Tokens.surfaceSolid
        border.color: Tokens.accent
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
                text: layer.trying ? qsTr("Keep this picture?") : qsTr("Started at %1").arg(layer.safe ? layer.safe.mode : "")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle
                font.weight: Tokens.weightSemibold
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
                text: layer.trying
                      ? qsTr("Going back to %1 in %2 s.").arg(layer.safe ? layer.safe.mode : "").arg(layer.seconds)
                      : qsTr("Your screen did not say which resolutions it can show, so the box started at %1 instead of your %2. Switch now? If the screen stays black, wait: the picture comes back by itself after 15 seconds.")
                            .arg(layer.safe ? layer.safe.mode : "").arg(layer.safe ? layer.safe.savedMode : "")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                lineHeight: 1.2
            }
            Item { width: 1; height: Tokens.spaceS }
            ButtonRow {
                id: buttons
                visible: layer.offering
                width: parent.width
                active: layer.activeFocus
                buttons: [{ key: "switch", label: qsTr("Switch to %1").arg(layer.safe ? layer.safe.savedMode : "") },
                          { key: "later", label: qsTr("Not now") }]
                onPressed: (key) => layer.press(key)
            }
            HintBar {
                visible: layer.trying
                hints: [["OK", qsTr("Keep")], [qsTr("Back"), qsTr("Undo")]]
            }
        }
    }

    // After the rescue key: a short note at the top, no keys taken
    Panel {
        id: rescueNote
        function show() { visible = true; noteTimer.restart() }
        visible: false
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: Tokens.safeY
        width: noteText.implicitWidth + 2 * padding
        height: noteText.implicitHeight + 2 * padding
        padding: Tokens.spaceM
        color: Tokens.surfaceSolid
        border.color: Tokens.accent
        Text {
            id: noteText
            text: qsTr("Picture set to 720p. Change it in Settings, Resolution.")
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
        }
        Timer {
            id: noteTimer
            interval: 8000
            onTriggered: rescueNote.visible = false
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "volumeUp" || action === "volumeDown")
            Backend.changeVolume(action === "volumeUp" ? 1 : -1)
        else if (action === "mute")
            Backend.toggleMute()
        else if (layer.trying && action === "ok") {
            Session.pictureKept = true
            Backend.keepVideoMode()
        }
        else if (layer.trying && action === "back")
            Backend.revertVideoMode()
        else if (layer.offering && action === "back")
            layer.dismissed = true
        else if (layer.offering)
            buttons.handle(action)
        event.accepted = true   // nothing else while the offer or the trial shows
    }
}
