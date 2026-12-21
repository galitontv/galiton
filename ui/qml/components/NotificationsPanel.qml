import QtQuick
import NoNameOS

// The notifications panel on Home (mockup boards N3-N5): slides in from the right edge (from the left
// in Arabic, through the layout mirroring) over a dimmed Home. Newest first; unread ones have a dot.
// Up/Down move, OK opens the notification's place (openScreen), Yellow clears all, Back closes.
// Everything is marked read when the panel closes, so the dots still show while it is open.
FocusScope {
    id: panel

    property bool shown: false
    signal closed()
    signal openScreen(string name)

    readonly property var items: Notifications.items
    // How many were new when it opened (the chip keeps it while the panel shows)
    property int unreadCount: 0

    // How many rows show their message cut short (the PC tour checks that every one shows in full)
    function cutTexts() {
        let cut = 0
        for (let i = 0; i < list.count; ++i) {
            const row = list.itemAtIndex(i)
            if (!row || row.textCut)
                ++cut
        }
        return cut
    }
    function open() {
        unreadCount = Notifications.unread
        list.currentIndex = 0
        list.positionViewAtBeginning()
        shown = true
        forceActiveFocus()
    }
    function close() {
        if (!shown)
            return
        shown = false
        focus = false   // or the screen's focus would come straight back to the hidden panel
        Notifications.markAllRead()
        closed()
    }

    visible: opacity > 0
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Tokens.motionFast } }

    // Home stays visible but steps back
    Rectangle {
        anchors.fill: parent
        color: Tokens.background
        opacity: Tokens.shade(0.62)
    }

    Rectangle {
        id: sheet
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        anchors.rightMargin: panel.shown ? 0 : -Tokens.spaceXL
        Behavior on anchors.rightMargin { NumberAnimation { duration: Tokens.motionFast; easing.type: Easing.OutCubic } }
        width: 720
        color: Tokens.surfaceSolid

        // The edge toward Home
        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: Tokens.line
        }

        // Heading: bell, title, and how many are new
        Row {
            id: heading
            anchors.left: parent.left
            anchors.leftMargin: Tokens.spaceXL - Tokens.spaceS
            anchors.top: parent.top
            anchors.topMargin: Tokens.safeY
            spacing: Tokens.spaceS + 2
            height: 64
            LineGlyph {
                anchors.verticalCenter: parent.verticalCenter
                width: 40
                height: 40
                name: "bell"
                color: Tokens.accentHi
                stroke: 1.9
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Notifications")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle
                font.weight: Tokens.weightSemibold
            }
        }
        Rectangle {
            visible: panel.unreadCount > 0
            anchors.right: parent.right
            anchors.rightMargin: Tokens.safeX
            anchors.verticalCenter: heading.verticalCenter
            height: newText.implicitHeight + Tokens.spaceXS + 4
            width: newText.implicitWidth + 2 * Tokens.spaceS
            radius: height / 2
            color: Tokens.withAlpha(Tokens.accentHi, 0.16)
            Text {
                id: newText
                anchors.centerIn: parent
                text: qsTr("%1 new").arg("⁦" + panel.unreadCount + "⁩")
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                font.weight: Tokens.weightSemibold
            }
        }

        ListView {
            id: list
            visible: panel.items.length > 0
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: heading.bottom
            anchors.bottom: hints.top
            anchors.topMargin: Tokens.spaceM
            anchors.bottomMargin: Tokens.spaceM
            anchors.leftMargin: Tokens.spaceXL - Tokens.spaceS - Tokens.spaceXS
            anchors.rightMargin: Tokens.safeX - Tokens.spaceS
            topMargin: Tokens.spaceS
            bottomMargin: Tokens.spaceS
            clip: true
            interactive: false
            keyNavigationEnabled: false
            focus: true
            spacing: Tokens.spaceXS
            model: panel.items
            highlightMoveDuration: 0
            cacheBuffer: 10000   // 20 rows at most: all exist, so scrolling to one is exact

            delegate: Item {
                id: row
                required property var modelData
                required property int index
                readonly property var info: Notifications.describe(modelData)
                readonly property bool focused: ListView.isCurrentItem && panel.shown
                readonly property bool unread: !modelData.read
                readonly property bool textCut: message.truncated
                width: ListView.view.width
                height: Math.max(96, body.implicitHeight + 2 * Tokens.spaceM)

                Focusable {
                    anchors.fill: parent
                    // Inset so the growth and the ring are not cut by the list's edges
                    anchors.leftMargin: Tokens.spaceS
                    anchors.rightMargin: Tokens.spaceS
                    radius: Tokens.radiusM
                    focusScale: 1.02
                    focused: row.focused

                    Rectangle {
                        anchors.fill: parent
                        radius: Tokens.radiusM
                        color: row.focused ? Tokens.surface2 : "transparent"
                    }
                    // Unread dot, on the edge toward Home
                    Rectangle {
                        visible: row.unread
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceXS - 2
                        anchors.verticalCenter: icon.verticalCenter
                        width: 10
                        height: 10
                        radius: 5
                        color: Tokens.accentHi
                    }
                    Rectangle {
                        id: icon
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceM
                        anchors.top: parent.top
                        anchors.topMargin: Tokens.spaceM
                        width: 56
                        height: 56
                        radius: 28
                        color: row.info.tone === "accent" ? Tokens.accent
                             : row.info.tone === "ok" ? Tokens.ok
                             : row.info.tone === "warn" ? Tokens.warn
                             : Tokens.withAlpha(Tokens.textSecondary, 0.18)
                        LineGlyph {
                            anchors.centerIn: parent
                            width: 30
                            height: 30
                            name: row.info.glyph
                            color: row.info.tone === "accent" ? Tokens.textPrimary
                                 : row.info.tone === "neutral" ? Tokens.textSecondary : Tokens.background
                        }
                    }
                    Text {
                        id: when
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceM
                        anchors.top: parent.top
                        anchors.topMargin: Tokens.spaceM + 4
                        text: Notifications.ago(row.modelData.time)
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                    }
                    Column {
                        id: body
                        anchors.left: icon.right
                        anchors.leftMargin: Tokens.spaceM - 4
                        anchors.right: when.left
                        anchors.rightMargin: Tokens.spaceS
                        anchors.top: parent.top
                        anchors.topMargin: Tokens.spaceM
                        spacing: 6
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            text: row.info.title
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            color: row.unread ? Tokens.textPrimary : Tokens.withAlpha(Tokens.textPrimary, 0.8)
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                            font.weight: row.unread ? Tokens.weightSemibold : Tokens.weightRegular
                        }
                        // The message is never cut: the row grows with it (an account name may be 60 characters)
                        Text {
                            id: message
                            width: parent.width
                            visible: text !== ""
                            horizontalAlignment: Text.AlignLeft
                            text: row.info.text
                            wrapMode: Text.Wrap
                            lineHeight: 1.1
                            color: row.unread ? Tokens.textSecondary : Tokens.withAlpha(Tokens.textSecondary, 0.8)
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                    }
                }
            }
        }

        // Nothing to show (board N5)
        Column {
            visible: panel.items.length === 0
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: Tokens.spaceXL
            anchors.rightMargin: Tokens.safeX
            anchors.verticalCenter: parent.verticalCenter
            spacing: Tokens.spaceM
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 120
                height: 120
                radius: 60
                color: Tokens.withAlpha(Tokens.sheen, 0.06)
                LineGlyph {
                    anchors.centerIn: parent
                    width: 60
                    height: 60
                    name: "bell"
                    color: Tokens.textSecondary
                    stroke: 1.6
                }
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: qsTr("No notifications")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSubtitle
                font.weight: Tokens.weightMedium
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: qsTr("Messages from the box, the Store and software updates show up here.")
                wrapMode: Text.Wrap
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
        }

        HintBar {
            id: hints
            anchors.left: parent.left
            anchors.leftMargin: Tokens.spaceXL - Tokens.spaceS
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Tokens.safeY
            hints: panel.items.length > 0
                   ? [["OK", qsTr("Open")], ["", qsTr("Clear all"), Tokens.keyYellow], [qsTr("Back"), qsTr("Close")]]
                   : [[qsTr("Back"), qsTr("Close")]]
        }
    }

    function move(step) {
        if (items.length === 0)
            return
        list.currentIndex = Math.max(0, Math.min(items.length - 1, list.currentIndex + step))
        list.positionViewAtIndex(list.currentIndex, ListView.Contain)
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        // Power and volume keep working while the panel is open
        if (action === "power" || action === "volumeUp" || action === "volumeDown" || action === "mute")
            return
        if (action === "up") {
            move(-1)
        } else if (action === "down") {
            move(1)
        } else if (action === "ok") {
            const n = items[list.currentIndex]
            const screen = n ? Notifications.describe(n).screen : ""
            if (screen !== "") {
                close()
                panel.openScreen(screen)
            }
        } else if (action === "yellow") {
            Notifications.clear()
            unreadCount = 0
        } else if (action === "back") {
            close()
        }
        event.accepted = true
    }
}
