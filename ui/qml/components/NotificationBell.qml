import QtQuick
import NoNameOS

// The notifications bell on Home (mockup boards N1/N2): a round button, a red badge with the number
// of unread notifications ("9+" above 9, nothing at 0). It takes focus like other pieces (lift and
// glow); Home moves to it with the remote and opens the panel on OK. The drawing never mirrors.
FocusScope {
    id: bell

    property real size: 60
    signal activated()

    width: size
    height: size
    Accessible.role: Accessible.Button
    Accessible.name: Notifications.unread > 0 ? qsTr("Notifications, %1 new").arg(Notifications.unread)
                                              : qsTr("Notifications")

    Focusable {
        id: face
        anchors.fill: parent
        radius: width / 2
        showRing: false
        focused: bell.activeFocus

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: face.focused ? Tokens.textPrimary : Tokens.withAlpha(Tokens.sheen, 0.06)
            border.width: face.focused ? 0 : 2
            border.color: Tokens.withAlpha(Tokens.sheen, 0.22)
        }
        LineGlyph {
            anchors.centerIn: parent
            width: bell.size * 0.52
            height: width
            name: "bell"
            color: face.focused ? Tokens.background : Tokens.textPrimary
            stroke: face.focused ? 2 : 1.9
        }
        // The badge sits on the top corner away from the menu (top right, top left in Arabic)
        Rectangle {
            visible: Notifications.unread > 0
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.rightMargin: -12
            anchors.topMargin: -10
            height: 34
            width: Math.max(height, count.implicitWidth + 2 * Tokens.spaceXS + 6)
            radius: height / 2
            color: Tokens.alert
            border.width: 3
            border.color: Tokens.background
            Text {
                id: count
                anchors.centerIn: parent
                text: Notifications.unread > 9 ? "9+" : String(Notifications.unread)
                color: Tokens.alertText
                font.family: Tokens.fontFamily
                font.pixelSize: 19
                font.weight: Tokens.weightBold
            }
        }
    }

    Keys.onPressed: (event) => {
        if (Remote.action(event.key) === "ok") {
            bell.activated()
            event.accepted = true
        }
    }
}
