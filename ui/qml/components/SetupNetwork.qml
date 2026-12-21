import QtQuick
import NoNameOS

// Setup wizard, Network (docs/DECISIONS.md "Wizard: resolution and network steps"): shown only when
// the box has no network address (the wizard decides, Setup.qml networkMissing). Says whether the
// cable is plugged in (the bridge's box information, read-only) and offers Try again; the box finds
// its address by itself (DHCP), nothing here changes the network. Satellite TV works without it, so
// the wizard's button reads Skip until the box is connected. Wi-Fi comes later.
FocusScope {
    id: step

    signal toContinue()

    readonly property var ports: (Backend.boxInfo.network || []).filter(n => !n.wifi)
    readonly property var connectedPort: (Backend.boxInfo.network || []).find(n => n.ip) || null
    readonly property bool connected: connectedPort !== null
    readonly property bool cable: ports.some(n => n.cable === true)
    property bool checking: false

    function focusFirst() {
        tryButton.forceActiveFocus()
    }
    function focusLast() {
        tryButton.forceActiveFocus()
    }
    function check() {
        checking = true
        checkTimer.restart()
        Backend.loadBoxInfo()
    }

    onVisibleChanged: if (visible) check()
    Timer {
        id: checkTimer
        interval: 1500
        onTriggered: step.checking = false
    }

    // ---- What to do ----
    Rectangle {
        id: helpCard
        anchors.left: parent.left
        anchors.top: parent.top
        width: 900
        height: helpColumn.implicitHeight + 2 * Tokens.spaceL
        radius: Tokens.radiusL
        color: Tokens.surface
        border.color: step.connected ? Tokens.ok : Tokens.warn
        border.width: 2
        Column {
            id: helpColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Tokens.spaceL
            spacing: Tokens.spaceM
            Text {
                width: parent.width
                text: step.connected ? qsTr("The box is connected") : qsTr("Plug in a network cable")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSubtitle
                font.weight: Tokens.weightMedium
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
            }
            Text {
                width: parent.width
                text: step.connected ? qsTr("Press Continue.")
                    : qsTr("Connect the box's network socket to your router with a cable, then press Try again. The box finds its address by itself.")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
                lineHeight: 1.15
            }
            Text {
                width: parent.width
                visible: !step.connected
                text: qsTr("Wi-Fi comes later (USB Wi-Fi sticks need their own drivers).")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
            }
        }
    }

    Focusable {
        id: tryButton
        anchors.left: parent.left
        anchors.top: helpCard.bottom
        anchors.topMargin: Tokens.spaceXL
        width: tryLabel.implicitWidth + 2 * Tokens.spaceL
        height: 76
        radius: Tokens.buttonRadius(height)
        showRing: false
        focused: activeFocus
        Rectangle {
            anchors.fill: parent
            radius: Tokens.buttonRadius(height)
            color: tryButton.focused ? Tokens.textPrimary : Tokens.surface2
        }
        Text {
            id: tryLabel
            anchors.centerIn: parent
            text: step.checking ? qsTr("Checking…") : qsTr("Try again")
            color: tryButton.focused ? Tokens.background : Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightMedium
        }
        Keys.onPressed: (event) => {
            const action = Remote.action(event.key)
            if (action === "ok") {
                step.check()
                event.accepted = true
            } else if (action === "down") {
                step.toContinue()
                event.accepted = true
            }
        }
    }

    // ---- Status on the far side ----
    Rectangle {
        anchors.right: parent.right
        anchors.top: parent.top
        width: parent.width - helpCard.width - Tokens.spaceXL
        height: statusColumn.implicitHeight + 2 * Tokens.spaceL
        radius: Tokens.radiusL
        color: Tokens.surfaceSolid
        border.color: Tokens.line
        Column {
            id: statusColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Tokens.spaceL
            spacing: Tokens.spaceS
            Text {
                width: parent.width
                text: qsTr("Cable")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                horizontalAlignment: Text.AlignLeft
            }
            Row {
                width: parent.width
                spacing: Tokens.spaceS
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16
                    height: 16
                    radius: 8
                    color: step.connected ? Tokens.ok : Tokens.warn
                }
                Text {
                    width: parent.width - 16 - parent.spacing
                    text: step.connected ? qsTr("Connected (%1)").arg("⁦" + step.connectedPort.ip + "⁩")
                        : step.cable ? qsTr("Plugged in, waiting for an address")
                        : Backend.boxInfo.network === undefined ? qsTr("Checking…")
                        : qsTr("Not connected")
                    color: step.connected ? Tokens.ok : Tokens.warn
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: Tokens.weightMedium
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
