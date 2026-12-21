import QtQuick
import NoNameOS

// Broadcast top part: a light shade at the top, day name, date and clock with seconds (top corner).
// Weather (left in the reference picture) is left out: it needs a weather source whose terms allow it (AGENTS legal rule).
Item {
    id: top
    objectName: "broadcastTop"
    required property var infobar
    property date stamp: new Date()
    // Seconds tick only while this part shows
    Timer { interval: 1000; repeat: true; running: top.visible; triggeredOnStart: true; onTriggered: top.stamp = new Date() }
    function latinDigits(text) { return String(text).replace(/[٠-٩]/g, d => String(d.charCodeAt(0) - 0x0660)) }
    readonly property color shadeColor: Tokens.styleColor("infobar.broadcast", "shade", "#15162a")

    Rectangle {
        width: parent.width
        height: 260
        gradient: Gradient {
            GradientStop { position: 0; color: top.infobar.fade(top.shadeColor, Tokens.shade(0.7)) }
            GradientStop { position: 1; color: top.infobar.fade(top.shadeColor, 0) }
        }
    }
    Column {
        objectName: "broadcastClock"
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX + Tokens.spaceS
        y: Tokens.safeY + Tokens.spaceL
        spacing: 2
        Text {
            text: top.stamp.toLocaleDateString(Qt.locale(Language.code), "dddd")
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightSemibold
        }
        Row {
            spacing: Tokens.spaceS
            Text {
                id: dateText
                text: top.infobar.ltr(Qt.formatDate(top.stamp, "dd/MM/yyyy"))
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
            }
            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 1; height: 20; color: top.infobar.fade(Tokens.textPrimary, 0.4) }
            Text {
                text: top.infobar.ltr(Qt.formatTime(top.stamp, "hh:mm:ss"))
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
            }
        }
    }
}
