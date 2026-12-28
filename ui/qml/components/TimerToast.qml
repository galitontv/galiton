import QtQuick
import NoNameOS

// A short line for a few seconds: what was saved (TimerWindow), that a recording or a reminder has just started
// (Main), or what was done with a recording (Recordings). Takes no keys. The screen places it.
Rectangle {
    id: toast
    property bool remind: false
    property bool plain: false   // without the mark
    property alias text: message.text
    readonly property bool running: timer.running
    function show(words, reminder) {
        text = words
        remind = reminder
        timer.restart()
    }
    function hide() { timer.stop() }

    visible: running
    width: Math.min(oneLine.width + (plain ? 0 : mark.width + Tokens.spaceM) + 2 * Tokens.spaceL + 2, 1300)
    height: message.implicitHeight + 2 * Tokens.spaceM
    radius: Tokens.radiusL
    color: Tokens.surfaceSolid
    border.width: 1
    border.color: Tokens.withAlpha(Tokens.accentHi, 0.3)

    Timer {
        id: timer
        interval: 6000
    }
    TimerMark {
        id: mark
        anchors.left: parent.left
        anchors.leftMargin: Tokens.spaceL
        anchors.verticalCenter: parent.verticalCenter
        visible: !toast.plain
        size: toast.plain ? 0 : 28
        remind: toast.remind
    }
    Text {
        id: message
        anchors.left: mark.right
        anchors.leftMargin: toast.plain ? 0 : Tokens.spaceM
        anchors.right: parent.right
        anchors.rightMargin: Tokens.spaceL
        anchors.verticalCenter: parent.verticalCenter
        horizontalAlignment: Text.AlignLeft
        wrapMode: Text.WordWrap
        maximumLineCount: 4
        elide: Text.ElideRight
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLabel
    }
    Text {
        id: oneLine   // the width the longest line wants
        visible: false
        text: message.text
        font: message.font
    }
}
