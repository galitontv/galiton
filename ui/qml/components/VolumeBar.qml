import QtQuick
import NoNameOS

// Volume bar: shows for 2 s after a volume key (level 0-100 and the number), top corner on the
// reading-end side. While the sound is muted a small "Muted" badge stays in that corner.
// Drawn shapes only (no icon font needed); numbers stay left-to-right in Arabic.
Item {
    id: bar
    anchors.fill: parent

    readonly property int level: Backend.volume.level !== undefined ? Backend.volume.level : 0
    readonly property bool muted: Backend.volume.muted === true
    property bool shown: false

    Connections {
        target: Backend
        function onVolumeShown() {
            bar.shown = true
            hideTimer.restart()
        }
    }
    Timer {
        id: hideTimer
        interval: 2000
        onTriggered: bar.shown = false
    }

    // Just below the header row, so the clock and Home's top bar stay visible
    readonly property int topGap: Tokens.safeY + 110

    Rectangle {
        id: panel
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: bar.topGap
        anchors.rightMargin: Tokens.safeX
        width: 520
        height: 88
        radius: Tokens.radiusL
        color: Tokens.surfaceSolid
        border.color: Tokens.line
        opacity: bar.shown ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Tokens.motionFast } }

        Text {
            id: label
            anchors.left: parent.left
            anchors.leftMargin: Tokens.spaceL
            anchors.verticalCenter: parent.verticalCenter
            width: 150
            horizontalAlignment: Text.AlignLeft
            text: bar.muted ? qsTr("Muted") : qsTr("Volume")
            elide: Text.ElideRight
            color: bar.muted ? Tokens.warn : Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
        }
        // The level as a filled line (empty-looking while muted)
        Rectangle {
            id: track
            anchors.left: label.right
            anchors.right: number.left
            anchors.rightMargin: Tokens.spaceM
            anchors.verticalCenter: parent.verticalCenter
            height: 10
            radius: 5
            color: Tokens.line
            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * Math.max(0, Math.min(1, bar.level / 100))
                radius: 5
                color: bar.muted ? Tokens.textSecondary : Tokens.accentHi
                opacity: bar.muted ? 0.4 : 1
            }
        }
        Text {
            id: number
            anchors.right: parent.right
            anchors.rightMargin: Tokens.spaceL
            anchors.verticalCenter: parent.verticalCenter
            width: 56
            horizontalAlignment: Text.AlignRight
            text: bar.level
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightMedium
        }
    }

    // While muted and the bar is hidden: a small badge so the viewer knows why there is no sound
    Rectangle {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: bar.topGap
        anchors.rightMargin: Tokens.safeX
        visible: bar.muted && !bar.shown
        width: mutedText.implicitWidth + 2 * Tokens.spaceM
        height: mutedText.implicitHeight + Tokens.spaceS
        radius: Tokens.radiusPill
        color: Tokens.surfaceSolid
        border.color: Tokens.warn
        Text {
            id: mutedText
            anchors.centerIn: parent
            text: qsTr("Muted")
            color: Tokens.warn
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
        }
    }
}
