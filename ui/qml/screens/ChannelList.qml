import QtQuick
import QtQuick.Effects
import NoNameOS

// Channel list (Design v2): bouquet tabs and channels on the reading side,
// a preview of the channel in focus on the other side, colour keys below.
// Up/Down move, Page Up/Down jump a page, Left/Right change the bouquet (TV channels) or group (IPTV),
// Red goes to the next source (TV channels, each IPTV account), Blue slides the groups in beside the channels,
// OK switches channel, Back returns (handled by Main).
// IPTV (docs/DECISIONS.md "IPTV module"): after the satellite lists, each IPTV account is its own tab
// with a row of sub-groups (All channels, Favourites, the groups shown in Apps > IPTV > Groups,
// Hidden). Rows come a page at a time (IptvChannelModel), so
// 100,000 channels stay fast. Yellow or Menu opens the channel's options
// (favourite, hide / show again). OK plays the channel through the box (Backend.iptvPlay) and opens
// the Watch screen; a refusal is said in plain words and nothing else changes.
FocusScope {
    id: list
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    // Asks Main to show another screen (a file name from qml/screens).
    signal openScreen(string name)

    readonly property real now: clock.now
    // The channel preview on the right and the messages under it share this width (the list ends left of it)
    readonly property int previewWidth: sideColumn ? Tokens.spaceXL * 10 : 760
    // The lists the viewer did not hide (setup wizard, channel lists step); refreshes when data arrives
    readonly property var bouquets: Session.shownBouquets
    // Tabs: the satellite lists, then every IPTV account (when the box has IPTV and the app is on)
    readonly property var iptvAccounts: Session.iptvShown ? (Backend.iptvRevision < 0 ? [] : Backend.iptvAccounts) : []
    readonly property var sources: bouquets.map(b => ({ kind: "bouquet", id: b.id, name: b.name }))
        .concat(iptvAccounts.map(a => ({ kind: "iptv", account: a.id, name: a.name, channels: a.channels })))
    readonly property bool sideColumn: (Settings.revision >= 0 ? Settings.value("channelListLayout", "top") : "top") === "side"
    // Keep the existing flattened source and paging models. Only Side groups TV bouquets together.
    readonly property var sideSources: (bouquets.length ? [{ kind: "tv", name: qsTr("TV channels") }] : [])
        .concat(iptvAccounts.map(a => ({ kind: "iptv", account: a.id, name: a.name })))
    readonly property int sideSourceIndex: iptv ? sideSources.findIndex(s => s.kind === "iptv" && s.account === source.account) : 0
    readonly property var columnItems: iptv ? chips : bouquets.map(b => ({ label: b.name }))
    readonly property int columnIndex: iptv ? chipIndex : bouquetIndex
    property string sideFocus: "channels"  // sources / column / channels; Back still goes to Main
    function changeSideSource(step) {
        if (sideSources.length < 2)
            return
        const i = (sideSourceIndex + step + sideSources.length) % sideSources.length
        const wanted = sideSources[i]
        const index = wanted.kind === "tv" ? Math.max(0, bouquets.findIndex(b => b.id === Session.openingBouquetId()))
                                          : sources.findIndex(s => s.kind === "iptv" && s.account === wanted.account)
        if (index >= 0) {
            places[placeKey()] = place()
            changeBouquet(index - bouquetIndex)
            returnTo(places[placeKey()])
        }
        syncTabs()
    }
    // Each source's last group and channel while the list is open: Red comes back to them (owner, 17 Dec)
    property var places: ({})
    function placeKey() { return iptv ? "iptv" + source.account : "tv" }
    function place() {
        // a channel still on its way (its page loads) counts as the one in focus
        const waiting = pendingRef !== ""
        return { filter: chip.filter || "", group: chip.group || "", bouquet: bouquetId,
                 ref: waiting ? pendingRef : focusedChannel.ref || "", row: waiting && iptv ? iptvChannels.wantRow : rows.currentIndex }
    }
    function returnTo(old) {
        if (!old)
            return
        if (!iptv) {
            const b = bouquets.findIndex(x => x.id === old.bouquet)
            if (b >= 0 && b !== bouquetIndex)
                changeBouquet(b - bouquetIndex)
        } else if (old.filter === "group") {
            targetGroup = old.group
            targetRow = old.row
            applyTarget()
        } else {
            chipIndex = Math.max(0, chips.findIndex(x => x.filter === old.filter))
            iptvChannels.wantRow = old.row
        }
        pendingRef = old.ref
        focusPending()
    }
    function changeColumn(step) {
        const next = Math.max(0, Math.min(columnItems.length - 1, columnIndex + step))
        if (next < 0 || next === columnIndex)
            return
        if (iptv)
            changeChip(next - chipIndex)
        else
            changeBouquet(next - bouquetIndex)
        syncTabs()
    }
    // Side navigation consumes only its own keys; playback/options/colour keys use the old path.
    function sideNavigation(action, forward, page) {
        // The same colour keys as the Top layout: Red = next source, Blue = the groups (here: their column)
        if (action === "red") {
            changeSideSource(1)
        } else if (action === "blue") {
            sideFocus = sideFocus === "column" ? "channels" : "column"
        } else if (sideFocus === "sources") {
            if (action === "left" || action === "right")
                changeSideSource(forward ? 1 : -1)
            else if (action === "down" || action === "ok")
                sideFocus = "column"
            else if (action !== "up")
                return false
        } else if (sideFocus === "column") {
            if (action === "left" || action === "right") {
                if (forward) sideFocus = "channels"
            } else if (action === "ok") {
                sideFocus = "channels"
            } else if (action === "up" && columnIndex <= 0) {
                if (sideSources.length > 1) sideFocus = "sources"
            } else if (action === "up" || action === "down") {
                changeColumn(action === "up" ? -1 : 1)
            } else if (action === "channelUp" || action === "channelDown") {
                changeColumn(action === "channelUp" ? -page : page)
            } else {
                return false
            }
        } else if (action === "left" || action === "right") {
            if (!forward) sideFocus = "column"
        } else if (action === "up" && rows.currentIndex <= 0) {
            sideFocus = sideSources.length > 1 ? "sources" : "column"
        } else {
            return false
        }
        return true
    }
    property int bouquetIndex: 0
    readonly property var source: sources[bouquetIndex] || ({})
    readonly property bool iptv: source.kind === "iptv"
    readonly property string bouquetId: !iptv && source.id ? source.id : ""
    readonly property ChannelModel channels: ChannelModel { bouquetId: list.bouquetId }
    // IPTV sub-groups of the account in the tab
    readonly property var iptvGroups: iptv ? (Backend.iptvRevision < 0 ? [] : Backend.iptvGroups(source.account)) : []
    readonly property var chips: !iptv ? [] : [{ filter: "all", group: "", label: qsTr("All channels") },
                                              { filter: "favorites", group: "", label: qsTr("Favourites") }]
        .concat(iptvGroups.filter(g => g.visible || (targetGroup !== null && g.name === targetGroup))
                          .map(g => ({ filter: "group", group: g.name, label: words.groupName(g.name) })))
        .concat([{ filter: "hidden", group: "", label: qsTr("Hidden") }])
    property int chipIndex: 0
    readonly property var chip: chips[Math.min(chipIndex, chips.length - 1)] || ({})
    // Top layout: Blue slides every group (IPTV) or bouquet in from the reading
    // side, the channels move over and the programme details leave (owner, 17 Dec). The channels follow the
    // cursor after a short pause; OK or Right stays there, Blue or Back returns to where the viewer was.
    property bool groupsOpen: false
    property var groupItems: []        // kept while open: the groups' own model is made anew when pages load
    property int groupCursor: 0
    property var groupsFrom: ({})      // where the viewer was: { column, ref, row }
    property real slide: groupsOpen ? 1 : 0   // 0 closed, 1 open
    Behavior on slide { NumberAnimation { duration: Tokens.motionFast * 1.5; easing.type: Easing.OutCubic } }
    readonly property int groupsShift: groupPanel.width + Tokens.spaceM
    function openGroups() {
        if (columnItems.length < 1)
            return
        groupItems = columnItems
        groupCursor = Math.max(0, columnIndex)
        const here = place()
        groupsFrom = { column: columnIndex, ref: here.ref, row: here.row }
        groupsOpen = true
        Qt.callLater(() => { groupList.currentIndex = groupCursor; groupList.positionViewAtIndex(groupCursor, ListView.Center) })
    }
    function moveGroup(step) {
        groupCursor = Math.max(0, Math.min(groupItems.length - 1, groupCursor + step))
        groupList.currentIndex = groupCursor
        groupSettle.restart()
    }
    Timer {
        id: groupSettle
        interval: 350   // quick presses pass over groups without loading each one
        onTriggered: list.changeColumn(list.groupCursor - list.columnIndex)
    }
    function closeGroups(stay) {
        groupSettle.stop()
        groupsOpen = false
        if (stay)
            return changeColumn(groupCursor - columnIndex)
        if (columnIndex === groupsFrom.column)
            return
        const back = groupsFrom
        changeColumn(back.column - columnIndex)
        if (iptv) {   // down to the same channel, its pages load first
            pendingRef = back.ref
            iptvChannels.wantRow = back.row
        } else {
            rows.currentIndex = Math.max(0, Math.min(rows.count - 1, back.row))
        }
    }
    onColumnItemsChanged: if (groupsOpen && columnItems.length !== groupItems.length) openGroups()   // they arrived just now
    // The group of the channel playing carries a dot, as the channel itself does
    function groupPlays(item, index) {
        const p = Backend.iptvPlaying
        if (iptv)
            return item.filter === "group" && p.state === "playing" && p.account === source.account && p.group === item.group
        return p.state !== "playing" && Backend.currentRef !== "" && !!bouquets[index] && bouquets[index].id === Session.zapBouquetId
    }
    function groupCount(item) {   // "" = not known without asking the box
        if (!iptv)
            return ""
        if (item.filter === "all")
            return source.channels || ""
        const found = item.filter === "group" ? iptvGroups.find(g => g.name === item.group) : undefined
        return found && found.channels !== undefined ? found.channels : ""
    }
    // A search result to open (Session.iptvOpen): its group gets a sub-group chip even when it is not
    // shown in the channel list (only for this visit), then the list loads down to its row
    property var targetGroup: null     // group name ("" = Other) while a target is pending
    property int targetRow: -1
    property string pendingRef: ""     // focused as soon as its row has arrived
    readonly property IptvChannelModel iptvChannels: IptvChannelModel {
        account: list.iptv ? list.source.account : 0
        filter: list.chip.filter || "all"
        group: list.chip.group || ""
    }
    // The search result's group chip, once the account's groups are known
    function applyTarget() {
        if (targetGroup === null)
            return
        const k = chips.findIndex(c => c.filter === "group" && c.group === targetGroup)
        if (k < 0) {
            if (Backend.iptvGroupsLoaded(source.account) && iptvGroups.length > 0) {
                targetGroup = null   // the group is gone (a refresh): look in All channels
                chipIndex = 0
                iptvChannels.wantRow = -1
            }
            return
        }
        chipIndex = k
        iptvChannels.wantRow = targetRow
        targetGroup = null
        syncTabs()
    }
    function focusPending() {
        if (pendingRef === "")
            return
        const index = rowsModel.indexOf(pendingRef)
        if (index < 0)
            return
        rows.currentIndex = index
        rows.positionViewAtIndex(index, ListView.Center)
        pendingRef = ""
        iptvChannels.wantRow = -1
        updateFocused()
    }
    function openTarget() {
        const t = Session.iptvOpen
        if (!t || !t.key || !iptv || t.account !== source.account)
            return
        Session.iptvOpen = ({})
        pendingRef = t.ref
        targetRow = t.groupIndex >= 0 ? t.groupIndex : -1
        if (t.filter === "all" || t.filter === "favorites") {
            // the list the channel playing was picked from (bug 5)
            chipIndex = t.filter === "all" ? 0 : 1
            iptvChannels.wantRow = targetRow
            syncTabs()
        } else {
            targetGroup = t.group || ""
            applyTarget()
        }
        focusPending()   // already on screen when the rows were loaded before
    }
    // Bug 5: while an IPTV channel plays, the list opens on it: the list it was picked from when its
    // row there is known, else its own group (the box tells its row there), never "All channels" row 1.
    // Also after its stream stopped by itself (owner, 17 Dec: the list opened on TV channels instead)
    function openOnPlaying() {
        const p = Backend.iptvPlaying
        if (!Session.iptvShown || !(p.account > 0) || (Session.iptvOpen && Session.iptvOpen.key))
            return
        const z = Session.iptvZap
        const target = { account: p.account, key: p.key, ref: p.ref }
        const ownGroup = typeof p.group === "string"
        if (z.account === p.account && z.key === p.key && z.row >= 0)
            Object.assign(target, { filter: z.filter, group: z.group, groupIndex: z.row })
        else if (z.account === p.account && z.filter === "favorites")
            Object.assign(target, { filter: "favorites", group: "", groupIndex: -1 })
        else if (ownGroup)
            Object.assign(target, { filter: "group", group: p.group, groupIndex: typeof p.groupIndex === "number" && p.groupIndex >= 0 ? p.groupIndex : -1 })
        else
            Object.assign(target, { filter: "all", group: "", groupIndex: -1 })
        Session.iptvAccount = p.account
        Session.iptvOpen = target
        iptvRestored = false
    }
    readonly property var rowsModel: iptv ? iptvChannels : channels
    property bool optionsOpen: false   // Menu on an IPTV channel
    property string pendingNotice: ""  // said once the box has accepted a favourite / hidden change

    IptvText { id: words }

    // Set by hand, not a binding: the list fills while the screen is being built, and a
    // binding read that early can miss it
    property var focusedChannel: ({})
    function updateFocused() { focusedChannel = rowsModel.get(rows.currentIndex) }
    Connections {
        target: list.rowsModel
        function onCountChanged() {
            if (rows.currentIndex < 0 && list.rowsModel.count > 0)
                rows.currentIndex = 0   // the list was emptied and filled again (Enigma2 restarted)
            list.updateFocused()
            list.focusPending()
        }
        function onDataChanged() { list.updateFocused() }
    }
    // Now/next of a channel: Enigma2's guide for satellite channels, the provider's for IPTV
    function nowNextFor(ch) {
        if (!ch || !ch.ref)
            return {}
        if (ch.iptv)
            return Backend.iptvEpgRevision < 0 ? {} : Backend.iptvNowNext(ch.account, ch.key)
        return Backend.epgRevision < 0 ? {} : Backend.nowNext(ch.ref)
    }
    readonly property var preview: nowNextFor(focusedChannel)
    readonly property string iptvEmptyText: iptvChannels.loading ? qsTr("Loading…")
        : source.channels === 0 ? qsTr("No channels yet. Load them in Apps › IPTV.")
        : chip.filter === "favorites" ? qsTr("No favourites here yet. Press Yellow on a channel, then Add to favourites.")
        : chip.filter === "hidden" ? qsTr("No hidden channels.")
        : qsTr("This group has no channels.")

    function time(seconds) {
        return Qt.formatTime(new Date(seconds * 1000), "hh:mm")
    }
    function progress(programme) {
        if (!programme || !programme.start || programme.end <= programme.start)
            return 0
        return Math.max(0, Math.min(1, (now - programme.start) / (programme.end - programme.start)))
    }
    function fade(color, alpha) {
        return Qt.rgba(color.r, color.g, color.b, alpha)
    }
    function showNotice(text, long) {
        notice.text = text
        noticeTimer.interval = long ? 6000 : 3000
        noticeTimer.restart()
    }
    // OK on an IPTV channel: the one playing opens full screen, another one is asked for first
    property string playWanted: ""
    function playIptv(ch) {
        if (Backend.iptvPlaying.ref === ch.ref && Backend.iptvPlaying.state === "playing") {
            openScreen("Watch")
            return
        }
        playWanted = ch.ref
        const hidden = chip.filter === "hidden"
        if (!Session.playIptv(ch, hidden ? "all" : chip.filter, chip.group, hidden ? -1 : rows.currentIndex))
            showNotice(words.playErrorText("no answer"), true)
    }
    // Starts on the channel playing now when it is in this bouquet.
    function selectCurrent() {
        const index = rowsModel.indexOf(Backend.currentRef)
        rows.currentIndex = Math.max(0, index)
        rows.positionViewAtIndex(rows.currentIndex, ListView.Center)
        updateFocused()
    }
    function changeBouquet(step) {
        if (sources.length === 0)
            return
        bouquetIndex = (bouquetIndex + step + sources.length) % sources.length
        chipIndex = 0
        targetGroup = null
        pendingRef = ""
        iptvChannels.wantRow = -1
        if (!iptv)
            Session.bouquetId = source.id   // the guide opens on it
        Session.iptvAccount = iptv ? source.account : 0
        syncTabs()
        selectCurrent()
        console.info(iptv ? "IPTV account:" : "Bouquet:", source.name, rowsModel.count, "channels")
    }
    // Keys (owner, 17 Dec): Red goes to the next source (TV channels, each IPTV account), round. Left/Right change
    // the source's bouquet (TV channels) or group (IPTV), from anywhere in the list, round. Ch+/Ch- page.
    readonly property int arrowRoom: !sideColumn && columnItems.length > 1 ? 36 : 0   // beside the group pills
    property int arrowLit: 0   // -1 / 1: the arrow of the key just pressed
    Timer { id: arrowOff; interval: 250; onTriggered: list.arrowLit = 0 }
    function changeInSource(step) {
        arrowLit = step
        arrowOff.restart()
        const round = (i, n) => ((i % n) + n) % n
        if (iptv) {
            if (chips.length > 1)
                changeChip(round(chipIndex + step, chips.length) - chipIndex)
        } else if (bouquets.length > 1) {
            changeBouquet(round(bouquetIndex + step, bouquets.length) - bouquetIndex)
        }
    }
    function changeChip(step) {
        chipIndex = Math.max(0, Math.min(chips.length - 1, chipIndex + step))
        syncTabs()
        rows.currentIndex = 0
    }
    // The tab and sub-group rows get a new model when accounts or groups arrive, which puts them
    // back at the start: put them on the chosen one again (not a binding, the views reset it)
    function syncTabs() {
        if (sideColumn) {
            sideTabs.currentIndex = Math.max(0, sideSourceIndex)
            sideTabs.positionViewAtIndex(sideTabs.currentIndex, ListView.Contain)
            columnRows.currentIndex = Math.max(0, columnIndex)
            columnRows.positionViewAtIndex(columnRows.currentIndex, ListView.Contain)
        }
        // Top layout (owner, 8 Dec): tabs = the sources (TV channels, each IPTV account), the row
        // under them = the source's bouquets or groups, like the Side column
        tabs.currentIndex = Math.max(0, sideSourceIndex)
        tabs.positionViewAtIndex(tabs.currentIndex, ListView.Contain)
        if (columnItems.length > 0) {
            chipRow.currentIndex = Math.max(0, Math.min(columnIndex, columnItems.length - 1))
            chipRow.positionViewAtIndex(chipRow.currentIndex, ListView.Contain)
            // ...then 96 px in from either end, out of the fade zone (not past the row's own ends)
            const item = chipRow.itemAtIndex(chipRow.currentIndex)
            if (item) {
                const room = 96
                const at = item.x - chipRow.contentX
                let x = chipRow.contentX
                if (at < room)
                    x = item.x - room
                else if (at + item.width > chipRow.width - room)
                    x = item.x + item.width - (chipRow.width - room)
                chipRow.contentX = Math.max(chipRow.originX, Math.min(x, chipRow.originX + chipRow.contentWidth - chipRow.width))
            }
        }
    }
    onChipsChanged: {
        applyTarget()
        Qt.callLater(syncTabs)
    }
    function toggleFavorite(ch) {
        pendingNotice = ch.favorite ? qsTr("Removed from favourites.") : qsTr("Added to favourites.")
        if (!Backend.iptvSetFavorite(ch.account, ch.key, !ch.favorite))
            showNotice(words.errorText("no answer"))
    }
    function toggleHidden(ch) {
        pendingNotice = ch.hidden ? qsTr("The channel shows again.") : qsTr("Hidden. You find it under Hidden to show it again.")
        if (!Backend.iptvSetHidden(ch.account, ch.key, !ch.hidden))
            showNotice(words.errorText("no answer"))
    }
    Connections {
        target: Backend
        function onIptvDone(action, ok, error) {
            if (action !== "favorite" && action !== "hidden")
                return
            list.showNotice(ok ? list.pendingNotice : words.errorText(error))
        }
        function onIptvPlayDone(ok, error, channel) {
            if (channel.ref !== list.playWanted)
                return
            list.playWanted = ""
            if (ok)
                list.openScreen("Watch")
            else
                list.showNotice(words.playErrorText(error), true)
        }
        function onIptvStreamEnded(channel) {
            list.showNotice(words.playErrorText(channel.why === "start" ? "not started" : channel.why === "recording" ? "recording" : "stream ended"), true)
        }
    }

    Backdrop {
        anchors.fill: parent
        sideShade: 0.94
        lowShade: 0.6
    }

    Logo {
        id: logo
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: parent.top
        anchors.topMargin: Tokens.safeY
    }
    Clock {
        id: clock
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.verticalCenter: logo.verticalCenter
    }

    // Source tabs (TV channels, each IPTV account): Red changes them. One row that scrolls. Outside the
    // channels' panel: they stay in place while the groups slide in (owner, 17 Dec).
    ListView {
        id: tabs
        visible: !list.sideColumn
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX - Tokens.spaceM
        anchors.top: logo.bottom
        anchors.topMargin: Tokens.spaceL
        width: panel.width
        height: Tokens.textBody * 1.4 + 2 * Tokens.spaceXS
        orientation: ListView.Horizontal
        spacing: Tokens.spaceXS
        clip: true
        interactive: false
        highlightMoveDuration: Tokens.motionFast
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: 0
        preferredHighlightEnd: width
        model: list.sideSources
        delegate: Rectangle {
            required property var modelData
            required property int index
            readonly property bool selected: index === list.sideSourceIndex
            width: tabRow.implicitWidth + 2 * Tokens.spaceM
            height: tabs.height
            radius: Tokens.buttonRadius(height)
            color: selected ? Tokens.accent : list.fade(Tokens.textPrimary, 0.08)
            Row {
                id: tabRow
                anchors.centerIn: parent
                spacing: Tokens.spaceS
                // IPTV accounts carry a small tag, so they are not taken for satellite lists
                Text {
                    visible: parent.parent.modelData.kind === "iptv"
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("IPTV")
                    color: parent.parent.selected ? Tokens.textPrimary : Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    font.weight: Tokens.weightSemibold
                }
                Text {
                    id: tab
                    width: Math.min(implicitWidth, 520)
                    elide: Text.ElideRight
                    text: parent.parent.modelData.name
                    color: parent.parent.selected ? Tokens.textPrimary : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }
        }
    }

    ListView {
        id: sideTabs
        visible: list.sideColumn && list.sideSources.length > 1
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Tokens.safeX
        anchors.rightMargin: Tokens.safeX
        anchors.top: logo.bottom
        anchors.topMargin: Tokens.spaceL
        height: visible ? Tokens.textBody * 1.4 + 2 * Tokens.spaceXS : 0
        orientation: ListView.Horizontal
        spacing: Tokens.spaceS
        clip: true
        interactive: false
        model: list.sideColumn ? list.sideSources : []
        delegate: Rectangle {
            required property var modelData
            required property int index
            readonly property bool selected: index === list.sideSourceIndex
            readonly property bool focused: selected && list.sideFocus === "sources"
            width: Math.min(sourceLabel.implicitWidth, Tokens.spaceXL * 9) + 2 * Tokens.spaceM
            height: sideTabs.height
            radius: Tokens.buttonRadius(height)
            color: selected ? Tokens.accent : list.fade(Tokens.textPrimary, 0.08)
            border.color: focused ? Tokens.focusRing : Tokens.line
            border.width: focused ? Tokens.focusRingWidth : 0
            Text {
                id: sourceLabel
                anchors.centerIn: parent
                width: Math.min(implicitWidth, Tokens.spaceXL * 9)
                text: parent.modelData.kind === "iptv" ? qsTr("IPTV") + " \u00b7 " + parent.modelData.name : parent.modelData.name
                elide: Text.ElideRight
                color: parent.selected ? Tokens.textPrimary : Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightSemibold
            }
        }
    }
    Rectangle {
        id: sidePanel
        visible: list.sideColumn
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: sideTabs.bottom
        anchors.topMargin: sideTabs.visible ? Tokens.spaceM : 0
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY
        width: Tokens.spaceXL * 6 + Tokens.spaceM
        radius: Tokens.radiusL
        color: list.fade(Tokens.background, Tokens.shade(0.8))
        Text {
            id: columnHeading
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: Tokens.spaceL
            anchors.top: parent.top
            anchors.topMargin: Tokens.spaceS
            text: list.iptv ? qsTr("Groups") : qsTr("Bouquets")
            color: Tokens.accentHi
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            font.weight: Tokens.weightSemibold
            horizontalAlignment: Text.AlignLeft
        }
        ListView {
            id: columnRows
            anchors.fill: parent
            anchors.topMargin: columnHeading.height + Tokens.spaceL
            anchors.margins: Tokens.spaceS
            anchors.bottomMargin: Tokens.spaceS
            model: list.sideColumn ? list.columnItems : []
            interactive: false
            clip: true
            reuseItems: true
            spacing: Tokens.spaceXS
            highlightMoveDuration: Tokens.motionFast
            delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property bool selected: index === list.columnIndex
                readonly property bool focused: selected && list.sideFocus === "column"
                width: columnRows.width
                height: Tokens.spaceXL + Tokens.spaceM
                radius: Tokens.radiusM
                color: selected ? list.fade(Tokens.accent, 0.28) : list.fade(Tokens.background, 0)
                border.color: focused ? Tokens.focusRing : Tokens.line
                border.width: focused ? Tokens.focusRingWidth : 0
                Text {
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceS
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignLeft
                    text: parent.modelData.label
                    elide: Text.ElideRight
                    color: parent.selected ? Tokens.textPrimary : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: parent.selected ? Tokens.weightSemibold : Tokens.weightRegular
                }
            }
        }
    }

    // ---- Channels side ----
    // Starts a little outside the safe area so the row text lines up with it.
    Item {
        id: panel
        anchors.left: parent.left
        anchors.leftMargin: list.sideColumn ? Tokens.safeX + sidePanel.width + Tokens.spaceS - Tokens.spaceM : Tokens.safeX - Tokens.spaceM
        anchors.top: list.sideColumn ? sideTabs.bottom : tabs.bottom
        anchors.topMargin: list.sideColumn ? (sideTabs.visible ? Tokens.spaceM : 0) : Tokens.spaceS
        // Open groups: the list moves over the key bar's place, so it ends above it
        anchors.bottom: list.sideColumn || list.groupsOpen ? keys.top : parent.bottom
        anchors.bottomMargin: list.sideColumn || list.groupsOpen ? Tokens.spaceS : Tokens.safeY
        width: 800
        transform: Translate { x: list.slide * list.groupsShift * (Language.rtl ? -1 : 1) }

        // The source's bouquets (TV channels) or groups (IPTV): Left/Right from anywhere, or Up from
        // the first channel
        ListView {
            id: chipRow
            visible: !list.sideColumn && list.columnItems.length > 0
            opacity: 1 - list.slide   // the open group list takes its place
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: list.arrowRoom
            anchors.rightMargin: list.arrowRoom
            anchors.top: parent.top
            height: visible ? Tokens.textBody * 1.4 + 2 * Tokens.spaceXS : 0
            orientation: ListView.Horizontal
            spacing: Tokens.spaceXS
            clip: true
            interactive: false
            highlightMoveDuration: Tokens.motionFast
            highlightRangeMode: ListView.ApplyRange
            // The selected bouquet stays out of the fade zone at both ends while the row scrolls
            preferredHighlightBegin: 96
            preferredHighlightEnd: width - 96
            // Soft fade at an end with more bouquets beyond it, so the viewer sees there are more
            // (owner, 8 Dec). One small mask for the row; the mask sits next to the row, never inside it.
            readonly property bool moreLeft: Language.rtl ? !atXEnd : !atXBeginning
            readonly property bool moreRight: Language.rtl ? !atXBeginning : !atXEnd
            layer.enabled: visible && (moreLeft || moreRight)
            layer.effect: MultiEffect {
                maskEnabled: true
                maskSource: chipFade
                maskThresholdMin: 0.5   // soft zone 0..1: follows the mask's alpha
                maskSpreadAtMin: 1
            }
            model: list.columnItems
            delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property bool selected: index === list.columnIndex
                width: Math.min(chipText.implicitWidth, 420) + 2 * Tokens.spaceM
                height: chipRow.height
                radius: Tokens.buttonRadius(height)
                color: selected ? list.fade(Tokens.accent, 0.55) : list.fade(Tokens.textPrimary, 0.08)
                Text {
                    id: chipText
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, 420)
                    elide: Text.ElideRight
                    text: parent.modelData.label
                    color: parent.selected ? Tokens.textPrimary : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }
        }

        // Left/Right change the group: an arrow at each end of the row, never faded, lit for a moment when
        // pressed (owner, 17 Dec)
        Repeater {
            model: [-1, 1]
            Text {
                required property int modelData
                readonly property bool lit: list.arrowLit === modelData
                visible: chipRow.visible && list.arrowRoom > 0
                opacity: 1 - list.slide
                x: (modelData < 0) !== Language.rtl ? 0 : parent.width - width
                width: list.arrowRoom
                y: chipRow.y - 5   // the sign sits low in its line
                height: chipRow.height
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: (modelData < 0) !== Language.rtl ? "‹" : "›"
                color: lit ? Tokens.accentHi : Tokens.textSecondary
                scale: lit ? 1.25 : 1
                font.family: Tokens.fontFamily
                font.pixelSize: Math.round(Tokens.textSubtitle * 1.3)
                font.weight: Tokens.weightSemibold
            }
        }

        // While the groups are open: the cursor's group over its channels, in the pills' place
        Text {
            visible: list.slide > 0
            opacity: list.slide
            anchors.left: parent.left
            anchors.leftMargin: Tokens.spaceM
            anchors.right: parent.right
            anchors.rightMargin: Tokens.spaceM
            anchors.verticalCenter: chipRow.verticalCenter
            horizontalAlignment: Text.AlignLeft
            elide: Text.ElideRight
            text: (list.groupItems[list.groupCursor] || ({ label: "" })).label
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightSemibold
        }

        // The bouquet row's fade (see chipRow): see-through at an end with more bouquets, solid 96 px in.
        // Only its alpha counts (not a colour on screen).
        Rectangle {
            id: chipFade
            anchors.fill: chipRow
            visible: false
            layer.enabled: chipRow.layer.enabled
            readonly property real zone: Math.min(0.4, 96 / Math.max(1, width))
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Qt.rgba(1, 1, 1, chipRow.moreLeft ? 0 : 1) }
                GradientStop { position: chipFade.zone; color: Qt.rgba(1, 1, 1, 1) }
                GradientStop { position: 1 - chipFade.zone; color: Qt.rgba(1, 1, 1, 1) }
                GradientStop { position: 1; color: Qt.rgba(1, 1, 1, chipRow.moreRight ? 0 : 1) }
            }
        }

        ListView {
            id: rows
            opacity: list.groupsOpen && groupSettle.running ? 0.4 : 1   // still the group before
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: list.sideColumn ? parent.top : chipRow.visible ? chipRow.bottom : parent.top
            // Room above the first and below the last row for the focus growth and its border,
            // which the clip would otherwise cut; the rows themselves stay where they were.
            anchors.topMargin: list.sideColumn ? 0 : Tokens.spaceM - Tokens.spaceXS
            topMargin: Tokens.spaceXS
            bottomMargin: Tokens.spaceXS
            anchors.bottom: parent.bottom
            clip: true
            focus: true
            spacing: Tokens.spaceXS
            keyNavigationEnabled: false
            interactive: false
            onCurrentIndexChanged: list.updateFocused()
            highlightMoveDuration: Tokens.motionFast
            highlightRangeMode: ListView.ApplyRange
            preferredHighlightBegin: 120
            preferredHighlightEnd: height - 120
            model: list.rowsModel
            // Rows that leave the screen are kept and filled with the next channel instead of being
            // built again (page down built about 7 new rows per press, ~15 ms each on the box).
            reuseItems: true
            // No rows built ahead in the background: with reused rows it gains nothing, and a row
            // still being built when the bouquet changes made Qt warn "DelegateModel::cancel".
            cacheBuffer: 0
            // Rows are rebuilt only for what is on screen, so thousands of channels stay smooth.
            // Full-width slot with the row inset on both sides, so the 3% focus growth and its
            // ring are not clipped by the list's edges (the list places delegates itself).
            delegate: Item {
                id: slot
                required property var modelData
                required property int index
                width: ListView.view.width
                height: 112
                z: row.focused ? 1 : 0
                // Soft fade near an edge with more channels beyond it (owner, 7 Dec): see-through at the
                // list's edge, solid 80 px in. Only rows inside that zone get a mask layer (usually one
                // at each end), never the row in focus; every other row is drawn as before.
                readonly property real rowTop: y - ListView.view.contentY
                function alphaAt(at) {
                    const v = ListView.view
                    const zone = 80
                    const fromTop = v.atYBeginning ? zone : at
                    const fromBottom = v.atYEnd ? zone : v.height - at
                    return Math.max(0, Math.min(1, Math.min(fromTop, fromBottom) / zone))
                }
                readonly property real alphaTop: alphaAt(rowTop)
                readonly property real alphaBottom: alphaAt(rowTop + height)
                readonly property bool fading: !row.focused && (alphaTop < 1 || alphaBottom < 1)
                // The mask sits next to the row, never inside the masked item (Qt does not support that)
                // and its alpha is all that counts (not a colour on screen)
                Rectangle {
                    id: fadeMask
                    anchors.fill: parent
                    visible: false
                    layer.enabled: slot.fading
                    gradient: Gradient {
                        GradientStop { position: 0; color: Qt.rgba(1, 1, 1, slot.alphaTop) }
                        GradientStop { position: 1; color: Qt.rgba(1, 1, 1, slot.alphaBottom) }
                    }
                }

            Focusable {
                id: row
                readonly property var modelData: slot.modelData
                readonly property var programme: list.nowNextFor(modelData).now || {}
                anchors.fill: parent
                anchors.leftMargin: Tokens.spaceM
                anchors.rightMargin: Tokens.spaceM
                radius: Tokens.radiusM
                focusScale: 1.03
                showRing: false
                focused: slot.ListView.isCurrentItem && slot.ListView.view.activeFocus && !list.groupsOpen && !list.optionsOpen && (!list.sideColumn || list.sideFocus === "channels")
                // The edge fade (see slot): only rows in the fade zone, never the one in focus
                layer.enabled: slot.fading
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: fadeMask
                    // Soft zone = threshold ± spread: 0.5 with full spread follows the mask's alpha 0..1
                    // (threshold 0 put it at -1..0, so every row stayed solid)
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1
                }

                Rectangle {
                    anchors.fill: parent
                    radius: Tokens.radiusM
                    color: row.focused ? Tokens.surfaceSolid : list.fade(Tokens.surfaceSolid, 0.55)
                    border.color: row.focused ? Tokens.focusRing : "transparent"
                    border.width: Tokens.focusRingWidth
                }
                Text {
                    id: number
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    width: 72
                    horizontalAlignment: Text.AlignLeft
                    text: row.modelData.number
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                }
                ChannelLogo {
                    id: picon
                    anchors.left: number.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 112
                    height: 68
                    name: row.modelData.name
                    picon: row.modelData.picon || ""
                }
                Column {
                    anchors.left: picon.right
                    anchors.leftMargin: Tokens.spaceM
                    anchors.right: parent.right
                    anchors.rightMargin: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Tokens.spaceXS
                    Row {
                        width: parent.width
                        spacing: Tokens.spaceS
                        AppIcon {
                            id: star
                            visible: row.modelData.favorite === true
                            anchors.verticalCenter: parent.verticalCenter
                            width: visible ? 26 : 0
                            height: 26
                            kind: "star"
                            tone: Tokens.live
                        }
                        Text {
                            width: parent.width - (star.visible ? star.width + parent.spacing : 0)
                            horizontalAlignment: Text.AlignLeft
                            text: row.modelData.name + ((row.modelData.iptv ? Backend.iptvPlaying.state === "playing" && Backend.iptvPlaying.ref === row.modelData.ref
                                                                            : Backend.currentRef === row.modelData.ref) ? "  •" : "")
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSubtitle
                            font.weight: Tokens.weightMedium
                            elide: Text.ElideRight
                        }
                    }
                    Item {
                        width: parent.width
                        height: programmeTitle.implicitHeight
                        Text {
                            id: programmeTitle
                            anchors.left: parent.left
                            anchors.right: bar.visible ? bar.left : parent.right
                            anchors.rightMargin: Tokens.spaceS
                            horizontalAlignment: Text.AlignLeft
                            text: row.programme.title || qsTr("No programme info")
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            elide: Text.ElideRight
                        }
                        ProgressLine {
                            id: bar
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 140
                            height: 6
                            visible: row.programme.start !== undefined
                            value: list.progress(row.programme)
                            fill: Tokens.accentHi
                        }
                    }
                }
            }
            }
        }

        Text {
            anchors.left: parent.left
            anchors.leftMargin: Tokens.spaceM
            anchors.top: rows.top
            anchors.topMargin: Tokens.spaceL
            anchors.right: parent.right
            anchors.rightMargin: Tokens.spaceM
            visible: list.rowsModel.count === 0
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignLeft
            text: list.iptv ? list.iptvEmptyText : qsTr("This bouquet has no channels.")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
        }
    }

    // ---- Preview of the channel in focus ----
    Column {
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.bottom: keys.top
        // Above a message when one shows (an IPTV refusal can take two lines)
        anchors.bottomMargin: noticeTimer.running ? notice.height + Tokens.spaceL : Tokens.spaceXL
        width: list.previewWidth
        spacing: Tokens.spaceS
        visible: list.focusedChannel.ref !== undefined && !list.optionsOpen && opacity > 0
        opacity: 1 - list.slide

        Row {
            anchors.left: parent.left
            spacing: Tokens.spaceS
            visible: !!list.preview.now && list.preview.now.start !== undefined
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 14
                height: 14
                radius: 7
                color: Tokens.live
            }
            Text {
                text: qsTr("Now")
                color: Tokens.live
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
            Text {
                text: list.preview.now ? list.time(list.preview.now.start) + " – " + list.time(list.preview.now.end) : ""
                color: Tokens.live
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            text: (list.preview.now && list.preview.now.title) || list.focusedChannel.name || ""
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textHeading
            font.weight: Tokens.weightSemibold
            lineHeight: Language.rtl ? 1.2 : 1.05
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            text: (list.preview.now && list.preview.now.description)
                  || (list.preview.now && list.preview.now.title ? "" : qsTr("No programme info"))
            visible: text !== ""
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightLight
            wrapMode: Text.WordWrap
            maximumLineCount: 3
            elide: Text.ElideRight
        }
        Row {
            anchors.left: parent.left
            spacing: Tokens.spaceM
            visible: list.preview.next !== undefined && list.preview.next.title !== undefined
            Text {
                text: list.preview.next ? list.time(list.preview.next.start) : ""
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
            }
            Text {
                width: Math.min(implicitWidth, 600)
                text: (list.preview.next && list.preview.next.title) || ""
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                elide: Text.ElideRight
            }
        }
    }

    // ---- Every group or bouquet (Blue) ----
    Rectangle {
        id: groupPanel
        visible: list.slide > 0
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: tabs.bottom
        anchors.topMargin: Tokens.spaceS
        width: Tokens.spaceXL * 13
        height: Math.min(groupList.contentHeight + 2 * Tokens.spaceS, keys.y - y - Tokens.spaceS)
        transform: Translate { x: (list.slide - 1) * (groupPanel.width + Tokens.safeX) * (Language.rtl ? -1 : 1) }
        radius: Tokens.radiusL
        color: Tokens.surfaceSolid
        border.width: 1
        border.color: Tokens.line
        ListView {
            id: groupList
            anchors.fill: parent
            anchors.margins: Tokens.spaceS
            clip: true
            interactive: false
            spacing: 4
            model: list.groupItems
            highlightMoveDuration: Tokens.motionFast
            highlightRangeMode: ListView.ApplyRange
            preferredHighlightBegin: 72
            preferredHighlightEnd: height - 72
            delegate: Rectangle {
                id: groupRow
                required property var modelData
                required property int index
                readonly property bool current: index === list.groupCursor
                width: ListView.view.width
                height: 68
                radius: Tokens.radiusM
                color: current ? Tokens.textPrimary : list.fade(Tokens.textPrimary, 0)
                readonly property bool plays: list.groupPlays(modelData, index)
                Rectangle {
                    visible: groupRow.plays
                    anchors.left: groupName.right
                    anchors.leftMargin: Tokens.spaceS
                    anchors.verticalCenter: parent.verticalCenter
                    width: 10
                    height: 10
                    radius: 5
                    color: groupRow.current ? Tokens.background : Tokens.textPrimary
                }
                Text {
                    id: groupName
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    width: Math.min(implicitWidth, groupRow.width - count.width - 3 * Tokens.spaceM - (groupRow.plays ? Tokens.spaceS + 10 : 0))
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                    text: groupRow.modelData.label
                    // the group shown now keeps its accent while the cursor is elsewhere
                    color: groupRow.current ? Tokens.background : groupRow.index === list.groupsFrom.column ? Tokens.accentHi : Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: groupRow.current ? Tokens.weightSemibold : Tokens.weightRegular
                }
                Text {
                    id: count
                    anchors.right: parent.right
                    anchors.rightMargin: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    text: list.groupCount(groupRow.modelData)
                    color: groupRow.current ? Tokens.background : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }
        }
        // Soft ends while there are more groups beyond them (plain gradients in the panel's colour)
        Repeater {
            model: [true, false]   // top, bottom
            Rectangle {
                required property bool modelData
                visible: modelData ? !groupList.atYBeginning : !groupList.atYEnd
                anchors.left: groupList.left
                anchors.right: groupList.right
                y: modelData ? groupList.y : groupList.y + groupList.height - height
                height: 64
                gradient: Gradient {
                    GradientStop { position: 0; color: list.fade(Tokens.surfaceSolid, modelData ? 1 : 0) }
                    GradientStop { position: 1; color: list.fade(Tokens.surfaceSolid, modelData ? 0 : 1) }
                }
            }
        }
    }

    // ---- Colour keys; "ready: false" are dimmed and explain when pressed ----
    Row {
        id: keys
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY
        spacing: Tokens.spaceL
        // Arrow and OK hints first (owner, 7 Dec), then only the colour keys that work: the greyed-out
        // placeholders (Record, Move) made the bar too long. Words already translated elsewhere.
        HintBar {
            anchors.verticalCenter: parent.verticalCenter
            hints: list.optionsOpen ? [] : list.groupsOpen ? [["OK", qsTranslate("NotificationsPanel", "Open")]]
                 : [["OK", qsTranslate("Home", "Watch")]]
        }
        Repeater {
            model: [
                // Red = next source, Blue = groups (owner, 17 Dec)
                { color: Tokens.keyRed, label: qsTr("Source"), ready: !list.optionsOpen && list.sideSources.length > 1 },
                { color: Tokens.keyGreen, label: qsTr("Search"), ready: !list.optionsOpen },
                // Yellow opens the channel's options (favourite, hide), as Menu does (owner, 17 Dec)
                list.iptv ? { color: Tokens.keyYellow, ready: !list.groupsOpen && list.focusedChannel.ref !== undefined,
                              label: list.optionsOpen ? qsTranslate("NotificationsPanel", "Close") : qsTranslate("Apps", "Options") }
                          : { color: Tokens.keyYellow, label: qsTr("Move"), ready: false },
                { color: Tokens.keyBlue, ready: list.columnItems.length > 0 && !list.optionsOpen,
                                    label: list.groupsOpen ? qsTranslate("NotificationsPanel", "Close") : list.iptv ? qsTr("Groups") : qsTr("Bouquets") }
            ].filter(k => k.ready)
            delegate: Row {
                required property var modelData
                spacing: Tokens.spaceS
                opacity: modelData.ready ? 1 : 0.45
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 22
                    height: 22
                    radius: 6
                    color: parent.modelData.color
                }
                Text {
                    text: parent.modelData.label
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }
        }
    }

    Text {
        id: notice
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.bottom: keys.top
        anchors.bottomMargin: Tokens.spaceS
        visible: noticeTimer.running && !list.optionsOpen
        // As wide as the preview column at most: a long refusal wraps instead of running into the list
        width: Math.min(implicitWidth, list.previewWidth)
        wrapMode: Text.WordWrap
        // Lines end at the screen edge in English and start at the right in Arabic (where the box sits on
        // the left: Arabic mirroring would otherwise turn AlignRight into left)
        horizontalAlignment: Language.rtl ? Text.AlignLeft : Text.AlignRight
        color: Tokens.warn
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
    }
    Timer {
        id: noticeTimer
        interval: 3000
    }

    // Options of an IPTV channel (Menu): favourite, hide or show again. Back closes.
    Panel {
        id: options
        visible: list.optionsOpen
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.bottom: keys.top
        anchors.bottomMargin: Tokens.spaceL
        width: 760
        height: optionsColumn.implicitHeight + 2 * padding
        Column {
            id: optionsColumn
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: Tokens.spaceM
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                text: list.focusedChannel.name || ""
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSubtitle
                font.weight: Tokens.weightMedium
            }
            ButtonRow {
                id: optionButtons
                width: parent.width
                active: list.optionsOpen && list.activeFocus
                buttons: [{ key: "favorite", label: list.focusedChannel.favorite ? qsTr("Remove from favourites") : qsTr("Add to favourites") },
                          { key: "hidden", label: list.focusedChannel.hidden ? qsTr("Show again") : qsTr("Hide") }]
                onPressed: (key) => {
                    list.optionsOpen = false
                    if (key === "favorite")
                        list.toggleFavorite(list.focusedChannel)
                    else
                        list.toggleHidden(list.focusedChannel)
                }
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        // Arabic is mirrored, so Left/Right follow what the viewer sees.
        const forward = (action === "right") !== Language.rtl
        const page = Math.max(1, Math.floor(rows.height / 120))
        if (optionsOpen) {
            if (action === "back" || action === "menu" || action === "yellow")
                optionsOpen = false
            else if (!optionButtons.handle(action) && action !== "up" && action !== "down")
                return
            event.accepted = true
            return
        }
        if (sideColumn && sideNavigation(action, forward, page)) {
            event.accepted = true
            return
        }
        if (groupsOpen) {
            const steps = { up: -1, down: 1, channelUp: -8, channelDown: 8 }
            if (steps[action])
                moveGroup(steps[action])
            else if (action === "ok" || ((action === "left" || action === "right") && forward))
                closeGroups(true)
            else if (action === "back" || action === "blue")
                closeGroups(false)
            else if (action === "red") {
                if (sideSources.length > 1) {
                    groupSettle.stop()
                    changeSideSource(1)
                    openGroups()
                }
            } else if (action === "green")
                openScreen("Search")
            else if (action !== "left" && action !== "right" && action !== "menu")
                return
            event.accepted = true
            return
        }
        if (action === "up" || action === "down") {
            if (rows.count > 0)
                rows.currentIndex = Math.max(0, Math.min(rows.count - 1, rows.currentIndex + (action === "up" ? -1 : 1)))
        } else if (action === "channelUp" || action === "channelDown") {
            if (rows.count > 0)
                rows.currentIndex = Math.max(0, Math.min(rows.count - 1, rows.currentIndex + (action === "channelUp" ? -page : page)))
        } else if (action === "left" || action === "right") {
            // The source's next bouquet (TV channels) or group (IPTV); Red changes the source
            list.changeInSource(forward ? 1 : -1)
        } else if (action === "blue") {
            list.openGroups()
        } else if (action === "red") {   // one source: nothing to change
            list.changeSideSource(1)
        } else if (action === "ok" && iptv) {
            if (list.focusedChannel.ref)
                list.playIptv(list.focusedChannel)
        } else if ((action === "menu" || action === "yellow") && iptv && list.focusedChannel.ref) {
            optionButtons.current = "favorite"
            optionsOpen = true
        } else if (action === "ok") {
            // OK zaps; OK on the channel already playing opens it full screen.
            if (list.focusedChannel.ref) {
                Session.zapBouquetId = list.bouquetId
                Session.bouquetId = list.bouquets[list.bouquetIndex].id
                const wasPlaying = list.focusedChannel.ref === Backend.currentRef
                Backend.zap(list.focusedChannel.ref)
                if (wasPlaying)
                    list.openScreen("Watch")
            }
        } else if (action === "green") {
            list.openScreen("Search")
        } else if (action === "yellow") {
            const names = { yellow: qsTr("Move") }
            list.showNotice(qsTr("%1 is not available yet.").arg(names[action]))
        } else {
            return   // Back and developer keys go to Main
        }
        event.accepted = true
    }

    // Opens on the list last opened while the UI runs, else on the start list
    Component.onCompleted: {
        if (Backend.iptvAvailable)
            Backend.loadIptvAccounts()
        bouquetIndex = Math.max(0, bouquets.findIndex(b => b.id === Session.openingBouquetId()))
        // A satellite/TNT channel plays (no IPTV channel, not even a stopped one): open on its bouquet, not on the IPTV account
        // shown last, or the list showed an IPTV channel in focus (owner, 7 Dec)
        if (!(Backend.iptvPlaying.account > 0) && Backend.currentRef !== "") {
            Session.iptvAccount = 0
            iptvRestored = true
            let zapped = bouquets.findIndex(b => b.id === Session.zapBouquetId)
            // Not known (the UI restarted, or the box zapped by itself): the bouquet opened last if it
            // has the channel, else the first bouquet that has it
            const has = b => b && Backend.channels(b.id).some(c => c.ref === Backend.currentRef)
            if (zapped < 0 && !has(bouquets[bouquetIndex]))
                zapped = bouquets.findIndex(has)
            if (zapped >= 0)
                bouquetIndex = zapped
        }
        started = true
        openOnPlaying()
        restoreIptv()
        syncTabs()
        selectCurrent()
    }
    // Back on the IPTV account shown last, as soon as the accounts are known (and only after the
    // start above: the accounts can arrive while the screen is still being built)
    property bool started: false
    property bool iptvRestored: Session.iptvAccount === 0
    function restoreIptv() {
        if (iptvRestored || !started)
            return
        const i = sources.findIndex(s => s.kind === "iptv" && s.account === Session.iptvAccount)
        if (i >= 0) {
            bouquetIndex = i
            iptvRestored = true
            selectCurrent()
            openTarget()
        } else if (Backend.iptvAccountsLoaded) {
            iptvRestored = true   // that account is gone
        }
    }
    onSourcesChanged: {
        restoreIptv()
        Qt.callLater(syncTabs)
    }
}
