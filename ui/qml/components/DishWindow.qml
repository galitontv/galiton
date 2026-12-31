import QtQuick
import NoNameOS

// The window of the dish, finder and scan pages: a list to choose from (satellites, countries, regions, transponders),
// a question with buttons, or a message. The page opens it with choose / ask / tell and passes the remote on:
// handle(action) is true when the window used it.
Item {
    id: win
    anchors.fill: parent

    property string mode: ""       // "", "list", "ask"
    readonly property bool shown: mode !== ""
    property string title: ""
    property string text: ""
    property var items: []         // [{ name, side, key }]
    property var buttons: []       // [{ key, label }]
    property var then: null        // called with the chosen item or the key of the button; Back calls nothing
    readonly property alias at: list.currentIndex

    function choose(newTitle, newItems, current, done) {
        title = newTitle
        text = ""
        items = newItems
        then = done
        mode = "list"
        list.currentIndex = Math.max(0, newItems.findIndex(i => i.key === current))
        list.positionViewAtIndex(list.currentIndex, ListView.Center)
    }
    function ask(newTitle, newText, newButtons, done) {
        title = newTitle
        text = newText
        buttons = newButtons
        then = done
        mode = "ask"
        row.current = newButtons[0].key
    }
    function tell(newTitle, newText) { ask(newTitle, newText, [{ key: "ok", label: qsTr("OK") }], null) }
    function close() {
        mode = ""
        items = []
    }

    function handle(action) {
        if (!shown || ["power", "volumeUp", "volumeDown", "mute", "exportLogs"].includes(action) || action.startsWith("dev"))
            return false
        if (action === "back") {
            close()
        } else if (mode === "ask") {
            row.handle(action)
        } else if (action === "ok") {
            const done = then, item = items[list.currentIndex]
            close()
            if (done && item)
                done(item)
        } else if (action === "up" || action === "down") {
            const next = list.currentIndex + (action === "up" ? -1 : 1)
            list.currentIndex = next < 0 ? items.length - 1 : next >= items.length ? 0 : next
        } else if (action === "channelUp" || action === "channelDown") {
            list.currentIndex = Math.max(0, Math.min(items.length - 1, list.currentIndex + (action === "channelUp" ? -8 : 8)))
        }
        return true
    }

    Rectangle {
        visible: win.shown
        anchors.fill: parent
        color: Tokens.withAlpha(Tokens.background, 0.82)
    }
    Rectangle {
        visible: win.shown
        anchors.centerIn: parent
        width: 1080
        height: body.implicitHeight + 2 * 48
        radius: Tokens.radiusL
        color: Tokens.surfaceSolid
        border.width: 1
        border.color: Tokens.withAlpha(Tokens.accentHi, 0.3)
        Column {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: 48
            anchors.leftMargin: 56
            anchors.rightMargin: 56
            spacing: Tokens.spaceM
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: win.title
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle - 4
                font.weight: Tokens.weightSemibold
            }
            Text {
                visible: win.text !== ""
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                lineHeight: 1.2
                textFormat: Text.PlainText
                text: win.text
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
            }
            ListView {
                id: list
                visible: win.mode === "list"
                width: parent.width
                height: visible ? Math.min(count, 8) * 82 : 0
                clip: true
                model: win.items
                highlightMoveDuration: Tokens.motionFast
                boundsBehavior: Flickable.StopAtBounds
                preferredHighlightBegin: 82
                preferredHighlightEnd: height - 82
                highlightRangeMode: ListView.ApplyRange
                delegate: Item {
                    id: one
                    required property var modelData
                    required property int index
                    width: list.width
                    height: 82
                    Focusable {
                        anchors.fill: parent
                        anchors.margins: 9   // room for the focus ring, which the list would cut off
                        radius: Tokens.radiusM
                        focusScale: 1.0
                        focused: one.index === list.currentIndex
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: parent.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.textPrimary, 0.05)
                        }
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: side.left
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: one.modelData.name
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                        }
                        Text {
                            id: side
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.PlainText
                            text: one.modelData.side || ""
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                }
            }
            ButtonRow {
                id: row
                anchors.left: parent.left   // under the text in Arabic too
                visible: win.mode === "ask"
                buttons: win.mode === "ask" ? win.buttons : []
                onPressed: (key) => {
                    const done = win.then
                    win.close()
                    if (done)
                        done(key)
                }
            }
        }
    }
}
