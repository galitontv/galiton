import QtQuick
import NoNameOS

// Setup wizard step 6, Channel lists (Design v2 has no screen for it): one card per TV list
// (bouquet) on the box with its channel count and where the channels come from. Read-only for the
// box: what the viewer chooses here is saved per profile in our settings (Session): OK shows or
// hides a list in our channel list and guide, Green makes it the start list they open on.
// "Edit lists in Enigma2" opens Enigma2's own channel list (handover "channels"; its Menu has the
// bouquet editor); the lists are read again after Exit. Decisions: docs/DECISIONS.md "Setup wizard".
// Also Settings > Channels & tuner > Your channel lists (screens/ListsScreen.qml, inSettings).
FocusScope {
    id: step

    property bool inSettings: false   // its own page in Settings: no Continue button below
    readonly property var lists: Session.allBouquets
    property int index: 0
    property string place: "cards"   // "cards" or "edit"
    property bool openFailed: false   // Enigma2's channel list did not open
    property string notice: ""        // why OK did nothing (start list, last list shown)

    signal toContinue()

    function focusFirst() {
        place = lists.length > 0 ? "cards" : "edit"
        forceActiveFocus()
    }
    function focusLast() {
        place = "edit"
        forceActiveFocus()
    }
    function sourceText(s) {
        if (s.internet > 0 && s.tuner > 0) return qsTr("Tuner and internet")
        if (s.internet > 0) return qsTr("Internet")
        return qsTr("Tuner")
    }
    function infoText(s) {
        if (!s.loaded) return qsTr("Reading…")
        if (s.count === 0) return qsTr("Empty")
        return qsTr("%n channel(s)", "", s.count) + " · " + sourceText(s)
    }
    function toggle() {
        const list = lists[index]
        if (!list)
            return
        const hide = !Session.isHidden(list.id)
        if (Session.setHidden(list.id, hide)) {
            notice = ""
            console.info("Channel lists:", hide ? "hidden" : "shown", "list", index + 1)
        } else {
            notice = Session.isStart(list.id) ? qsTr("The start list cannot be hidden. Make another list the start list first.")
                                              : qsTr("At least one list stays shown.")
        }
    }
    function makeStart() {
        const list = lists[index]
        if (!list)
            return
        Session.setStart(list.id)
        notice = ""
        console.info("Channel lists: start list", index + 1)
    }

    onListsChanged: index = Math.max(0, Math.min(index, lists.length - 1))
    // Back from Enigma2's channel list the backend reads the lists again by itself
    Connections {
        target: Backend
        function onHandoverFailed(screen, error) {
            if (step.visible)
                step.openFailed = true
        }
    }

    // ---- One card per list; three in a row, scrolls when there are many ----
    GridView {
        id: grid
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        // Room for the focus lift and ring around the cards (each card sits inside its cell)
        anchors.leftMargin: -Tokens.spaceS
        anchors.rightMargin: -Tokens.spaceS
        anchors.topMargin: -Tokens.spaceS
        height: Math.min(Math.ceil(count / 3) * cellHeight, keysRow.y - Tokens.spaceS - y)
        cellWidth: width / 3
        cellHeight: 140
        clip: true
        interactive: false
        model: step.lists
        currentIndex: step.index
        visible: count > 0

        delegate: Item {
            id: cell
            required property var modelData
            required property int index
            readonly property var summary: Backend.revision < 0 ? Backend.bouquetSummary(modelData.id) : Backend.bouquetSummary(modelData.id)
            readonly property bool hidden: Session.hiddenKeys.indexOf(Backend.channelKey(modelData.id)) >= 0
            readonly property bool start: Session.startBouquet.id === modelData.id
            width: grid.cellWidth
            height: grid.cellHeight

            Focusable {
                id: card
                anchors.fill: parent
                anchors.margins: Tokens.spaceS
                focused: step.activeFocus && step.place === "cards" && step.index === cell.index
                focusScale: 1.03

                Rectangle {
                    anchors.fill: parent
                    radius: Tokens.radiusL
                    color: card.focused ? Tokens.surface2 : Tokens.surfaceSolid
                    border.color: cell.start ? Tokens.accentHi : Tokens.line
                    border.width: cell.start ? 2 : 1
                }
                // Name, with Start list / Shown / Hidden at the end of the line
                Text {
                    id: nameText
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    anchors.right: badge.left
                    anchors.rightMargin: Tokens.spaceS
                    anchors.top: parent.top
                    anchors.topMargin: Tokens.spaceM
                    text: cell.modelData.name
                    opacity: cell.hidden ? 0.5 : 1
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: Tokens.weightMedium
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
                Row {
                    id: badge
                    anchors.right: parent.right
                    anchors.rightMargin: Tokens.spaceM
                    anchors.verticalCenter: nameText.verticalCenter
                    spacing: Tokens.spaceXS
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14
                        height: 14
                        radius: 7
                        color: cell.start ? Tokens.accentHi : cell.hidden ? Tokens.textSecondary : Tokens.ok
                    }
                    Text {
                        text: cell.start ? qsTr("Start list") : cell.hidden ? qsTr("Hidden") : qsTr("Shown")
                        color: cell.start ? Tokens.accentHi : Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        font.weight: cell.start ? Tokens.weightMedium : Tokens.weightRegular
                    }
                }
                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    anchors.right: parent.right
                    anchors.rightMargin: Tokens.spaceM
                    anchors.top: nameText.bottom
                    anchors.topMargin: Tokens.spaceXS
                    text: step.infoText(cell.summary)
                    opacity: cell.hidden ? 0.5 : 1
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
            }
        }
    }

    // No lists on the box (or no connection): say so instead of an empty space
    Text {
        visible: step.lists.length === 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        text: Backend.connected ? (step.inSettings ? qsTr("The box has no channel lists yet. Search for channels first.")
                                                   : qsTr("The box has no channel lists yet. Scan first, or continue and add lists later."))
                                : qsTr("Channel lists need the connection to the box.")
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLabel
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignLeft
    }

    // ---- What the keys do, and why OK did nothing ----
    Row {
        id: keysRow
        anchors.left: parent.left
        anchors.bottom: editRow.top
        anchors.bottomMargin: Tokens.spaceM
        spacing: Tokens.spaceL
        visible: step.lists.length > 0 && step.notice === ""
        Repeater {
            model: [
                { key: "OK", color: "transparent", label: qsTr("Show or hide") },
                { key: "", color: Tokens.ok, label: qsTr("Make start list") }
            ]
            delegate: Row {
                required property var modelData
                spacing: Tokens.spaceS
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.modelData.key ? okLabel.implicitWidth + Tokens.spaceS * 2 : 22
                    height: parent.modelData.key ? 34 : 22
                    radius: 6
                    color: parent.modelData.color
                    border.color: parent.modelData.key ? Tokens.textSecondary : "transparent"
                    border.width: parent.modelData.key ? 2 : 0
                    Text {
                        id: okLabel
                        anchors.centerIn: parent
                        text: parent.parent.modelData.key
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        font.weight: Tokens.weightMedium
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: parent.modelData.label
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }
        }
    }
    Text {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: keysRow.verticalCenter
        visible: step.notice !== ""
        text: step.notice
        color: Tokens.warn
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
        horizontalAlignment: Text.AlignLeft
        elide: Text.ElideRight
    }

    // ---- Edit lists in Enigma2 (its own channel list) ----
    Row {
        id: editRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        spacing: Tokens.spaceL

        Focusable {
            id: editButton
            width: editLabel.implicitWidth + 2 * Tokens.spaceL
            height: 76
            radius: Tokens.buttonRadius(height)
            showRing: false
            focused: step.activeFocus && step.place === "edit"
            Rectangle {
                anchors.fill: parent
                radius: Tokens.buttonRadius(height)
                color: editButton.focused ? Tokens.textPrimary : Tokens.surface2
            }
            Text {
                id: editLabel
                anchors.centerIn: parent
                text: qsTr("Edit lists in Enigma2")
                color: editButton.focused ? Tokens.background : Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                font.weight: Tokens.weightMedium
            }
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - editButton.width - parent.spacing
            text: step.openFailed ? (step.inSettings ? qsTr("This screen could not open on the box. Try again in a moment.")
                                                     : qsTr("This screen could not open on the box. Try again, or continue."))
                                  : qsTr("Opens the receiver's own channel list; its Menu key has the bouquet editor. Press Exit there to come back here.")
            color: step.openFailed ? Tokens.warn : Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignLeft
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        // Cards mirror in Arabic: the key towards the reading end moves on
        const forward = Language.rtl ? "left" : "right"
        const backward = Language.rtl ? "right" : "left"
        if (step.place === "cards") {
            if (action === forward && step.index + 1 < step.lists.length && (step.index + 1) % 3 !== 0) {
                step.index += 1
            } else if (action === backward && step.index % 3 !== 0) {
                step.index -= 1
            } else if (action === "down") {
                if (step.index + 3 < step.lists.length)
                    step.index += 3
                else if (Math.floor(step.index / 3) < Math.floor((step.lists.length - 1) / 3))
                    step.index = step.lists.length - 1   // a shorter last row
                else
                    step.place = "edit"
            } else if (action === "up") {
                if (step.index >= 3)
                    step.index -= 3
            } else if (action === "ok") {
                step.toggle()
            } else if (action === "green") {
                step.makeStart()
            } else if (action === forward || action === backward) {
                // at the end of a row: nothing
            } else {
                return
            }
            grid.positionViewAtIndex(step.index, GridView.Contain)
        } else {
            // Finish sits below and towards the reading end: Down and the forward key both reach it
            if (action === "down" || action === forward) {
                step.toContinue()
            } else if (action === "up") {
                if (step.lists.length > 0) {
                    step.place = "cards"
                    grid.positionViewAtIndex(step.index, GridView.Contain)
                }
            } else if (action === "ok") {
                step.openFailed = false
                if (!Backend.handover("channels"))
                    console.warn("Channel lists step: Enigma2's channel list could not open")
            } else {
                return
            }
        }
        event.accepted = true
    }
}
