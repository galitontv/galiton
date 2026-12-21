import QtQuick
import NoNameOS

// Channel search over every bouquet. An on-screen keyboard on the reading side (Latin or
// Arabic letters, digits), results on the other side. The number keys type digits at once,
// red deletes the last character. Arrows move on the keyboard; past its edge they go to
// the results and back. OK on a result watches that channel. Opens from Home's top bar
// and from the green key in the Channel list.
// IPTV (when the box has it and Apps > IPTV is on): channels of every account come after the
// satellite ones, tagged IPTV with their account's name. The box searches them (big accounts stay
// fast). OK on an IPTV result opens the channel list on its account and group, on that channel.
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)

    property string query: ""
    property bool arabicKeys: Language.rtl
    property bool resultsFocused: false

    readonly property int maxResults: 200
    readonly property var results: (Backend.revision < 0 ? (Backend.searchChannels(query, maxResults)) : (Backend.searchChannels(query, maxResults)))
    readonly property bool loading: (Backend.revision < 0 ? (query !== "" && !Backend.allChannelsLoaded()) : (query !== "" && !Backend.allChannelsLoaded()))
    readonly property var iptvResults: Session.iptvShown && query.trim() !== "" ? (Backend.iptvRevision < 0 ? [] : Backend.iptvSearch(query)) : []
    readonly property bool iptvLoading: Session.iptvShown && query.trim() !== "" && (Backend.iptvRevision < 0 || !Backend.iptvSearchLoaded(query))
    readonly property bool iptvMore: Session.iptvShown && (Backend.iptvRevision < 0 || Backend.iptvSearchMore(query))
    // Satellite channels first, then IPTV
    readonly property var allResults: results.concat(iptvResults)
    readonly property var focusedResult: resultsFocused ? (allResults[list.currentIndex] || ({})) : ({})

    readonly property var latin: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+&-.".split("")
    readonly property var arabic: "ابتثجحخدذرزسشصضطظعغفقكلمنهويءةى0123456789".split("")
    // Letter keys, then the wide keys (kind + label)
    readonly property var keys: {
        const list = (arabicKeys ? arabic : latin).map(ch => ({ kind: "char", label: ch }))
        list.push({ kind: "space", label: qsTr("Space") })
        list.push({ kind: "delete", label: qsTr("Delete") })
        list.push({ kind: "clear", label: qsTr("Clear") })
        list.push({ kind: "layout", label: arabicKeys ? "ABC" : "أ ب ت" })
        return list
    }
    readonly property int columns: 7

    function type(text) {
        if (query.length < 40)
            query += text
    }
    function press(key) {
        if (key.kind === "char")
            type(key.label)
        else if (key.kind === "space")
            type(" ")
        else if (key.kind === "delete")
            query = query.slice(0, -1)
        else if (key.kind === "clear")
            query = ""
        else if (key.kind === "layout")
            arabicKeys = !arabicKeys
    }
    function watch(item) {
        if (item.iptv) {
            // The channel list opens on its account and group, focused on it
            Session.iptvAccount = item.account
            Session.iptvOpen = item
            openScreen("ChannelList")
            return
        }
        Session.zapBouquetId = item.bouquetId
        Session.bouquetId = item.bouquetId
        Backend.zap(item.ref)
        openScreen("Watch")
    }
    onAllResultsChanged: if (resultsFocused && allResults.length === 0) resultsFocused = false

    ScreenFrame {
        anchors.fill: parent
        title: qsTr("Search channels")
        background: "dimmed"   // text on both sides over live TV: an even dark layer, like Apps (owner's TV check, 12 Dec)
        // Key hints as key + label pairs
        hints: page.resultsFocused
               ? [["OK", page.focusedResult.iptv ? qsTr("Open in the channel list") : qsTr("Watch")], ["0–9", qsTr("Type")], [qsTr("Back"), qsTr("Return")]]
               : [["OK", qsTr("Type")], ["0–9", qsTr("Digits")], [qsTr("Red"), qsTr("Delete")], [qsTr("Back"), qsTr("Return")]]

        // ---- Keyboard side ----
        Item {
            id: keyboardSide
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.topMargin: Tokens.spaceXS   // 8 px lower than the template's content area
            anchors.bottom: parent.bottom
            width: 7 * 96

            // What has been typed (names may be Latin or Arabic: the text takes its own direction)
            Rectangle {
                id: field
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: 88
                radius: Tokens.radiusM
                color: Tokens.surfaceSolid
                border.color: page.resultsFocused ? Tokens.line : Tokens.accent
                border.width: 2
                Text {
                    anchors.fill: parent
                    anchors.leftMargin: Tokens.spaceM
                    anchors.rightMargin: Tokens.spaceM
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignLeft
                    text: page.query !== "" ? page.query : qsTr("Type a channel name or number")
                    elide: Text.ElideLeft
                    color: page.query !== "" ? Tokens.textPrimary : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                }
            }

            GridView {
                id: grid
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: field.bottom
                anchors.topMargin: Tokens.spaceM
                anchors.bottom: parent.bottom
                cellWidth: width / page.columns
                cellHeight: 84
                interactive: false
                keyNavigationEnabled: false
                focus: !page.resultsFocused
                model: page.keys
                // The wide keys take the place of several letter keys: they come last, one per cell,
                // so the grid stays a simple grid that arrows can walk.
                delegate: Item {
                    id: key
                    required property var modelData
                    required property int index
                    readonly property bool focused: GridView.isCurrentItem && !page.resultsFocused
                    width: grid.cellWidth
                    height: grid.cellHeight
                    Focusable {
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceXS / 2
                        radius: Tokens.radiusS
                        focusScale: 1.05
                        focused: key.focused
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusS
                            color: key.focused ? Tokens.surface2 : Tokens.surface
                            border.color: Tokens.line
                        }
                        Text {
                            anchors.fill: parent
                            anchors.margins: 2
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: key.modelData.label
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: Tokens.textSmall - 6
                            color: key.modelData.kind === "char" ? Tokens.textPrimary : Tokens.accentHi
                            font.family: Tokens.fontFamily
                            font.pixelSize: key.modelData.kind === "char" ? Tokens.textLabel : Tokens.textSmall
                            font.weight: Tokens.weightMedium
                        }
                    }
                }
            }
        }

        // ---- Results side ----
        Item {
            id: resultSide
            anchors.left: keyboardSide.right
            anchors.leftMargin: Tokens.spaceXL
            anchors.right: parent.right
            anchors.top: keyboardSide.top
            anchors.bottom: keyboardSide.bottom

            Text {
                id: count
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: field.height
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                text: {
                    if (page.query === "")
                        return qsTr("Results show here as you type.")
                    const n = page.allResults.length
                    let t = n === 0
                            ? qsTr("No channel matches “%1”.").arg(page.query)
                            : page.results.length >= page.maxResults || page.iptvMore
                              ? qsTr("First %1 channels: type more to narrow down.").arg(n)
                              : qsTr("Channels found: %1").arg(n)
                    if (page.loading || page.iptvLoading)
                        t += "  " + qsTr("(still loading lists…)")
                    return t
                }
            }

            ListView {
                id: list
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: count.bottom
                // Room above the first and below the last row for the focus growth and its border
                anchors.topMargin: Tokens.spaceM - Tokens.spaceXS
                anchors.bottom: parent.bottom
                topMargin: Tokens.spaceXS
                bottomMargin: Tokens.spaceXS
                clip: true
                interactive: false
                keyNavigationEnabled: false
                highlightMoveDuration: 0
                model: page.allResults
                onCountChanged: if (currentIndex >= count) currentIndex = Math.max(0, count - 1)
                // Show the whole row with room for its focus border (Contain alone puts it flush with the clipped edge)
                onCurrentIndexChanged: { positionViewAtIndex(currentIndex, ListView.Contain); if (!currentItem) return; const m = Tokens.spaceXS; if (currentItem.y - contentY < m) contentY = Math.max(originY - topMargin, currentItem.y - m); else if (currentItem.y + currentItem.height - contentY > height - m) contentY = currentItem.y + currentItem.height - height + m }

                delegate: Item {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property bool focused: ListView.isCurrentItem && page.resultsFocused
                    readonly property var now: modelData.iptv
                        ? (Backend.iptvEpgRevision < 0 ? {} : (Backend.iptvNowNext(modelData.account, modelData.key).now || {}))
                        : (Backend.epgRevision < 0 ? (Backend.nowNext(modelData.ref).now || {}) : (Backend.nowNext(modelData.ref).now || {}))
                    width: ListView.view.width
                    height: 112

                    Focusable {
                        anchors.fill: parent
                        anchors.topMargin: Tokens.spaceXS / 2
                        anchors.bottomMargin: Tokens.spaceXS / 2
                        // Inset on both sides so the growth and the focus ring are not clipped by the list
                        anchors.leftMargin: Tokens.spaceS
                        anchors.rightMargin: Tokens.spaceS
                        radius: Tokens.radiusM
                        focusScale: 1.02
                        focused: row.focused

                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: row.focused ? Tokens.surface2 : Tokens.surface
                            border.color: row.modelData.ref === Backend.currentRef ? Tokens.live : Tokens.line
                        }
                        Text {
                            id: number
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            width: 72
                            horizontalAlignment: Text.AlignLeft
                            // IPTV channels have no number: a tag instead, so they are not taken for satellite ones
                            text: row.modelData.iptv ? qsTr("IPTV") : row.modelData.number > 0 ? row.modelData.number : ""
                            color: row.modelData.iptv ? Tokens.accentHi : Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: row.modelData.iptv ? Tokens.textSmall : Tokens.textLabel
                            font.weight: row.modelData.iptv ? Tokens.weightSemibold : Tokens.weightRegular
                        }
                        ChannelLogo {
                            id: picon
                            anchors.left: number.right
                            anchors.leftMargin: Tokens.spaceS
                            anchors.verticalCenter: parent.verticalCenter
                            width: 128
                            height: 80
                            name: row.modelData.name || ""
                            picon: row.modelData.picon || ""
                        }
                        Column {
                            anchors.left: picon.right
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                text: row.modelData.name || ""
                                elide: Text.ElideRight
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                            }
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                // The programme on now, else the list the channel is in; IPTV: always its account
                                text: row.modelData.iptv
                                      ? (row.now.title ? row.now.title + "  ·  " : "") + (row.modelData.accountName || "")
                                      : row.now.title ? row.now.title : (row.modelData.bouquetName || "")
                                elide: Text.ElideRight
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSmall
                            }
                        }
                    }
                }
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        // The results are on the far side of the keyboard: Right in English, Left in Arabic.
        const toResults = Language.rtl ? "left" : "right"
        const toKeys = Language.rtl ? "right" : "left"
        if (action.startsWith("digit")) {
            type(action.substring(5))
        } else if (action === "red") {
            query = query.slice(0, -1)
        } else if (page.resultsFocused) {
            if (action === "up")
                list.currentIndex = Math.max(0, list.currentIndex - 1)
            else if (action === "down")
                list.currentIndex = Math.min(list.count - 1, list.currentIndex + 1)
            else if (action === "channelUp")
                list.currentIndex = Math.max(0, list.currentIndex - 5)
            else if (action === "channelDown")
                list.currentIndex = Math.min(list.count - 1, list.currentIndex + 5)
            else if (action === toKeys)
                page.resultsFocused = false
            else if (action === "ok" && list.count > 0)
                watch(page.allResults[list.currentIndex])
            else if (action !== toResults)
                return   // Back and the rest go to Main
        } else {
            const i = grid.currentIndex
            const col = i % page.columns
            if (action === "up") {
                if (i - page.columns >= 0) grid.currentIndex = i - page.columns
            } else if (action === "down") {
                grid.currentIndex = Math.min(grid.count - 1, i + page.columns)
            } else if (action === toResults) {
                if (col === page.columns - 1 || i === grid.count - 1) {
                    if (list.count > 0) page.resultsFocused = true
                } else {
                    grid.currentIndex = i + 1
                }
            } else if (action === toKeys) {
                if (col > 0) grid.currentIndex = i - 1
            } else if (action === "ok") {
                press(page.keys[i])
            } else {
                return
            }
        }
        event.accepted = true
    }
}
