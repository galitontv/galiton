import QtQuick
import NoNameOS

// Current time (hh:mm). `now` (seconds since 1970) is shared so screens can
// use it for progress bars; it refreshes every 10 seconds.
Text {
    id: clock

    property real now: Date.now() / 1000

    text: Qt.formatTime(new Date(now * 1000), "hh:mm")
    color: Tokens.textPrimary
    font.family: Tokens.fontFamily
    font.pixelSize: Tokens.textLogo
    font.weight: Tokens.weightMedium

    Timer {
        interval: 10000
        running: true
        repeat: true
        onTriggered: clock.now = Date.now() / 1000
    }
}
