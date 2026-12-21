import QtQuick
import NoNameOS

// A horizontal row moved with the remote's left/right actions.
// In Arabic the row is mirrored, so left/right are swapped to match what the
// viewer sees. Delegates read `ListView.isCurrentItem && ListView.view.activeFocus`.
// Actions the row does not use (up, down, back...) go to the parent.
// holdToMove (Home's Apps row): a short OK press opens (on release), holding OK starts moving the tile
// in focus: Left/Right ask moveRequested(from, to) (the owner moves its data and returns true), OK or
// Back drops it (dropped()). Leaving the row while moving drops it too.
ListView {
    id: row

    signal activated(int index)
    signal moveRequested(int from, int to)
    signal dropped()
    // Left/Right past the first or last item go to the parent instead of being kept (Home's side
    // menu: Left from the first card reaches the menu). Off by default: other rows keep the key.
    property bool passEdges: false
    property bool holdToMove: false
    property bool moving: false
    property int holdMs: 600

    orientation: ListView.Horizontal
    spacing: Tokens.spaceL
    keyNavigationEnabled: false
    interactive: false
    highlightMoveDuration: Tokens.motionFast
    highlightRangeMode: ListView.ApplyRange
    preferredHighlightBegin: Tokens.spaceXL
    preferredHighlightEnd: width - Tokens.spaceXL

    function drop() {
        if (!moving)
            return
        moving = false
        row.dropped()
    }
    onActiveFocusChanged: if (!activeFocus) { holdTimer.stop(); drop() }

    Timer {
        id: holdTimer
        interval: row.holdMs
        onTriggered: if (row.count > 0) row.moving = true
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        const forward = (action === "right") !== (effectiveLayoutDirection === Qt.RightToLeft)
        if (moving) {
            // Power and volume still work; every other key only moves or drops the tile
            if (action === "power" || action === "volumeUp" || action === "volumeDown" || action === "mute")
                return
            if (action === "left" || action === "right") {
                const target = currentIndex + (forward ? 1 : -1)
                if (target >= 0 && target < count)
                    row.moveRequested(currentIndex, target)
            } else if ((action === "ok" && !event.isAutoRepeat) || action === "back") {
                drop()
            }
            event.accepted = true
        } else if (action === "left" || action === "right") {
            const target = currentIndex + (forward ? 1 : -1)
            if (target >= 0 && target < count)
                currentIndex = target
            else if (passEdges) {
                event.accepted = false
                return
            }
            event.accepted = true
        } else if (action === "ok") {
            if (!holdToMove)
                row.activated(currentIndex)
            else if (!event.isAutoRepeat)
                holdTimer.restart()
            event.accepted = true
        }
    }
    Keys.onReleased: (event) => {
        if (holdToMove && Remote.action(event.key) === "ok" && !event.isAutoRepeat && holdTimer.running) {
            holdTimer.stop()
            row.activated(currentIndex)
            event.accepted = true
        }
    }
}
