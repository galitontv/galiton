import QtQuick
import NoNameOS

// TV guide (Design v2): the focused programme on top, a channel x time grid
// below (2 hours, half-hour marks, orange line at "now"). Arrows move
// through programmes and channels; the grid scrolls by half an hour at the
// edges. Page Up/Down jump a page, Blue jumps a day, OK on a programme on
// now watches it. Back returns (handled by Main).
// It opens on the list the playing channel came from (its bouquet, or its IPTV account and group),
// on that channel (owner, 13 Dec); with nothing playing, on the list browsed last.
// Yellow opens a list picker: the satellite lists, then each IPTV account (when the box has IPTV and
// the app is on) with Favourites, All channels and its groups. IPTV rows and programmes come a page
// of channels at a time, as in the channel list.
FocusScope {
    id: guide
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    // Asks Main to show another screen (a file name from qml/screens).
    signal openScreen(string name)

    readonly property int slotSeconds: 30 * 60
    readonly property int windowSeconds: 4 * slotSeconds
    readonly property int visibleRows: 5
    readonly property real now: clock.now
    readonly property real today: now - now % slotSeconds
    // The grid starts half an hour back so the programme on now is readable.
    readonly property real earliest: today - slotSeconds
    // Local midnight at the end of today: anything from here on gets a day label.
    readonly property real tomorrow: { const d = new Date(now * 1000); d.setHours(24, 0, 0, 0); return d.getTime() / 1000 }

    // The bouquet shown: the one last opened, else the start list (setup wizard, channel lists
    // step). Hidden lists are left out.
    readonly property var bouquets: Session.shownBouquets
    // The IPTV account the channel list showed last, else a satellite list
    readonly property var iptvAccounts: Session.iptvShown ? (Backend.iptvRevision < 0 ? [] : Backend.iptvAccounts) : []
    // The Guide's own list (set when it opens and by the picker): an IPTV account with its filter and
    // group, else a satellite bouquet. The channel list's own choice is left alone.
    property int listAccount: 0
    property string listFilter: "all"   // "all", "favorites" or "group"
    property string listGroup: ""
    property string listBouquet: ""
    readonly property var iptvAccount: listAccount > 0 ? (iptvAccounts.find(a => a.id === listAccount) || null) : null
    readonly property bool iptv: iptvAccount !== null
    readonly property var bouquet: iptv ? ({}) : (bouquets.find(b => b.id === listBouquet) || Session.startBouquet)
    function iptvListName(filter, group) {
        return filter === "favorites" ? qsTr("Favourites") : filter === "group" ? (group || qsTr("Other")) : qsTr("All channels")
    }
    readonly property string listName: iptv ? iptvAccount.name + " · " + iptvListName(listFilter, listGroup) : (bouquet.name || "")
    readonly property ChannelModel satelliteChannels: ChannelModel { bouquetId: guide.iptv ? "" : (guide.bouquet.id || "") }
    readonly property IptvChannelModel iptvChannels: IptvChannelModel {
        account: guide.iptv ? guide.iptvAccount.id : 0
        filter: guide.listFilter
        group: guide.listGroup
    }
    readonly property var channels: iptv ? iptvChannels : satelliteChannels
    readonly property int pageSize: iptv ? Backend.iptvPageSize : Backend.guidePageSize

    property real windowStart: earliest
    readonly property real windowEnd: windowStart + windowSeconds
    // Only the pages of channels around the rows on screen (a bouquet can have thousands)
    readonly property int firstPage: Math.max(0, Math.floor((row - visibleRows) / pageSize))
    readonly property int lastPage: Math.max(0, Math.floor((row + visibleRows) / pageSize))
    // The guide is fetched in fixed 3-hour blocks, not for the 2 hours on screen: scrolling half
    // an hour then asks the box for nothing and keeps the same data (every scroll used to fetch a
    // new window and rebuild every row's programmes). The window needs one block, or two.
    readonly property int blockSeconds: 3 * 3600
    readonly property real firstBlock: windowStart - windowStart % blockSeconds
    readonly property real lastBlock: (windowEnd - 1) - (windowEnd - 1) % blockSeconds
    readonly property var guideData: iptv ? (Backend.iptvEpgRevision < 0 || Backend.iptvRevision < 0 ? ({}) : pagesOfGuide(firstPage, lastPage, firstBlock, lastBlock))
        : bouquet.id ? (Backend.epgRevision < 0 ? (pagesOfGuide(firstPage, lastPage, firstBlock, lastBlock)) : (pagesOfGuide(firstPage, lastPage, firstBlock, lastBlock))) : ({})

    property int row: 0
    property real cursor: now   // the time the focus follows from row to row
    // Set by hand, not a binding: the list fills while the screen is being built, and a
    // binding read that early missed it (the guide opened with no channel in focus)
    property var focusedChannel: ({})
    function updateFocused() { focusedChannel = channels.get(row) }
    onRowChanged: updateFocused()
    Connections {
        target: guide.channels
        function onCountChanged() {
            // the channel to open on, once its page is in
            if (guide.wantRef !== "") {
                const at = guide.channels.indexOf(guide.wantRef)
                if (at >= 0) { guide.row = at; guide.wantRef = "" }
            }
            // other channels (the model changes rows in place, no reset): keep the focus inside the list
            guide.row = Math.max(0, Math.min(guide.row, guide.channels.count - 1))
            guide.updateFocused()
        }
        function onDataChanged() { guide.updateFocused() }
    }
    readonly property var focusedProgramme: programmeAt(focusedChannel.ref, cursor)

    // Programmes of the channel pages and time blocks around the screen, per channel. A programme
    // running across a block edge comes in both blocks: it is kept once (same start).
    function pagesOfGuide(first, last, fromBlock, toBlock) {
        const result = {}
        for (let block = fromBlock; block <= toBlock; block += blockSeconds) {
            for (let page = first; page <= last; ++page) {
                const data = iptv ? Backend.iptvGuide(iptvAccount.id, listFilter, listGroup, page, block, block + blockSeconds)
                                  : Backend.guide(bouquet.id, block, block + blockSeconds, page)
                for (const ref in data) {
                    const known = result[ref]
                    if (!known) {
                        result[ref] = data[ref]
                    } else {
                        const starts = new Set(known.map(p => p.start))
                        result[ref] = known.concat(data[ref].filter(p => !starts.has(p.start)))
                    }
                }
            }
        }
        return result
    }
    // Same programmes (start, end, title)? Then a row keeps its blocks instead of building them again.
    function sameProgrammes(a, b) {
        if (a === b)
            return true
        if (!a || !b || a.length !== b.length)
            return false
        for (let i = 0; i < a.length; ++i) {
            if (a[i].start !== b[i].start || a[i].end !== b[i].end || a[i].title !== b[i].title)
                return false
        }
        return true
    }
    function programmesOf(ref) {
        return (ref && guideData[ref]) || []
    }
    // The programme covering time t, else the first one after it that is still on screen
    // (the data reaches beyond the window: it comes in 3-hour blocks).
    function programmeAt(ref, t) {
        const list = programmesOf(ref)
        return list.find(p => p.start <= t && t < p.end) || list.find(p => p.start > t && p.start < windowEnd) || {}
    }
    function onScreen(list) {
        return list.some(p => p.end > windowStart && p.start < windowEnd)
    }
    function time(seconds) {
        return Qt.formatTime(new Date(seconds * 1000), "hh:mm")
    }
    // A channel with a guide, shown at a time it has no programme (a gap in its schedule):
    // say so, instead of "No programme info" as for a channel without any guide.
    function emptyText(ch) {
        const nn = !ch || !ch.ref ? ({})
                 : ch.iptv ? (Backend.iptvEpgRevision < 0 ? ({}) : Backend.iptvNowNext(ch.account, ch.key))
                 : (Backend.epgRevision < 0 ? (Backend.nowNext(ch.ref)) : (Backend.nowNext(ch.ref)))
        const known = nn.now && nn.now.title || nn.next && nn.next.title
        return known ? qsTr("No programme at this time") : qsTr("No programme info")
    }
    // Day and month names in the UI language; the day number stays in Western digits
    // (numbers stay left-to-right, as everywhere in the UI).
    readonly property var uiLocale: Qt.locale(Language.code)   // looked up once, not per label
    function day(seconds) {
        const d = new Date(seconds * 1000)
        return uiLocale.dayName(d.getDay(), Locale.ShortFormat) + " " + d.getDate() + " "
               + uiLocale.monthName(d.getMonth(), Locale.ShortFormat)
    }
    function fade(color, alpha) {
        return Qt.rgba(color.r, color.g, color.b, alpha)
    }
    function showNotice(text) {
        notice.text = text
        noticeTimer.restart()
    }
    // OK on what is on now on an IPTV channel: the box plays it, then the Watch screen opens
    property string playWanted: ""
    IptvText { id: words }
    Connections {
        target: Backend
        function onIptvPlayDone(ok, error, channel) {
            if (channel.ref !== guide.playWanted)
                return
            guide.playWanted = ""
            if (ok)
                guide.openScreen("Watch")
            else
                guide.showNotice(words.playErrorText(error))
        }
    }
    // Keeps the cursor inside the window, scrolling half an hour at a time;
    // the last half hour stays free so the next programme can be read.
    function moveCursor(t) {
        t = Math.max(earliest, t)
        while (t < windowStart) windowStart -= slotSeconds
        while (t >= windowEnd - slotSeconds) windowStart += slotSeconds
        windowStart = Math.max(earliest, windowStart)
        cursor = t
    }
    // Next or previous programme in the focused row; a row without
    // programmes walks by half hours instead.
    function step(forward) {
        const p = focusedProgramme
        if (p.start === undefined) {
            moveCursor(cursor + (forward ? slotSeconds : -slotSeconds))
        } else if (forward) {
            moveCursor(Math.max(p.end, cursor + 60))
        } else {
            const earlier = programmesOf(focusedChannel.ref).filter(q => q.end <= p.start)
            if (earlier.length > 0)
                moveCursor(Math.max(earlier[earlier.length - 1].start, earliest))
            else if (windowStart > earliest)
                moveCursor(windowStart - 1)   // scroll back half an hour to look for earlier ones
        }
    }
    // The channel to focus once its list has loaded it ("" = done)
    property string wantRef: ""
    // Opens on the list the playing channel came from (as the channel list does), else the list browsed last
    function openOnPlaying() {
        const p = Backend.iptvPlaying
        if (Session.iptvShown && p.account > 0) {   // playing, or stopped by itself
            const z = Session.iptvZap
            let filter = "all", group = "", at = -1
            if (z.account === p.account && z.key === p.key && z.row >= 0) { filter = z.filter || "all"; group = z.group || ""; at = z.row }
            else if (z.account === p.account && z.filter === "favorites") filter = "favorites"
            else if (typeof p.group === "string") { filter = "group"; group = p.group; at = typeof p.groupIndex === "number" ? p.groupIndex : -1 }
            showList({ account: p.account, filter: filter, group: group }, p.ref, at)
        } else if (Backend.currentRef && bouquets.some(b => b.id === Session.zapBouquetId)) {
            showList({ account: 0, id: Session.zapBouquetId }, Backend.currentRef, -1)
        } else if (Session.iptvShown && Session.iptvAccount > 0) {
            showList({ account: Session.iptvAccount, filter: "all", group: "" }, Backend.currentRef, -1)
        } else {
            showList({ account: 0, id: Session.bouquetId }, Backend.currentRef, -1)
        }
    }
    function showList(list, ref, at) {
        listAccount = list.account || 0
        listFilter = list.filter || "all"
        listGroup = list.group || ""
        listBouquet = list.id || ""
        iptvChannels.wantRow = listAccount > 0 && at >= 0 ? at : -1
        const index = ref ? channels.indexOf(ref) : -1
        row = index >= 0 ? index : Math.max(0, at)
        wantRef = index >= 0 || !ref ? "" : ref
        updateFocused()
        console.info("Guide list:", listAccount > 0 ? "IPTV account " + listAccount + " " + listFilter + " " + listGroup : listBouquet)
    }
    // Yellow: the list picker (satellite lists, then each IPTV account's lists)
    property bool pickerOpen: false
    readonly property var pickerLists: {
        if (!pickerOpen)
            return []
        const lists = bouquets.map(b => ({ source: qsTr("Satellite"), account: 0, id: b.id, name: b.name }))
        for (const a of iptvAccounts) {
            const source = qsTr("IPTV") + " · " + a.name
            lists.push({ source: source, account: a.id, filter: "favorites", group: "", name: qsTr("Favourites") })
            lists.push({ source: source, account: a.id, filter: "all", group: "", name: qsTr("All channels") })
            const groups = Backend.iptvRevision < 0 ? [] : Backend.iptvGroups(a.id)
            for (const g of groups)
                if (g.visible !== false)
                    lists.push({ source: source, account: a.id, filter: "group", group: g.name, name: g.name || qsTr("Other") })
        }
        return lists
    }
    function isShown(l) {
        return l.account > 0 ? iptv && l.account === listAccount && l.filter === listFilter && l.group === listGroup
                             : !iptv && l.id === bouquet.id
    }
    function openPicker() {
        for (const a of iptvAccounts)
            Backend.iptvGroups(a.id)   // asks the box for the groups the first time
        pickerOpen = true
        picker.currentIndex = Math.max(0, pickerLists.findIndex(l => isShown(l)))
        picker.positionViewAtIndex(picker.currentIndex, ListView.Center)
    }
    function pick(l) {
        pickerOpen = false
        if (l)
            showList(l, "", 0)
    }
    function moveRow(delta) {
        if (channels.count > 0)
            row = Math.max(0, Math.min(channels.count - 1, row + delta))
    }

    Backdrop {
        anchors.fill: parent
        sideShade: 0.6
        lowShade: 0.95
    }

    Logo {
        id: logo
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: parent.top
        anchors.topMargin: Tokens.safeY
    }
    Text {
        anchors.left: logo.right
        anchors.leftMargin: Tokens.spaceXL
        anchors.verticalCenter: logo.verticalCenter
        text: guide.listName ? qsTr("Guide") + " · " + (guide.iptv ? qsTr("IPTV") + "  " : "") + guide.listName : qsTr("Guide")
        width: Math.min(implicitWidth, 1200)
        elide: Text.ElideRight
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLabel
    }
    Clock {
        id: clock
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.verticalCenter: logo.verticalCenter
    }

    // ---- Focused programme ----
    Column {
        id: head
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: parent.top
        anchors.topMargin: 180
        width: 1150
        spacing: Tokens.spaceS

        Text {
            anchors.left: parent.left
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            elide: Text.ElideRight
            text: (guide.focusedChannel.name || "") + (guide.focusedProgramme.start !== undefined
                  ? "    ‎" + guide.time(guide.focusedProgramme.start) + " – " + guide.time(guide.focusedProgramme.end)
                    + (guide.focusedProgramme.start >= guide.tomorrow ? "  ·  " + guide.day(guide.focusedProgramme.start) : "")
                  : "")
            color: Tokens.live
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
        }
        Text {
            anchors.left: parent.left
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            elide: Text.ElideRight
            visible: guide.channels.count > 0   // nothing to say about an empty list
            text: guide.focusedProgramme.title || guide.emptyText(guide.focusedChannel)
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textHeading
            font.weight: Tokens.weightSemibold
        }
        Text {
            anchors.left: parent.left
            width: 900
            height: Tokens.textLabel * 1.45 * 2
            horizontalAlignment: Text.AlignLeft
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            text: guide.focusedProgramme.description || ""
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightLight
            lineHeight: 1.1
        }
        // Colour keys (Record and Remind need the box's timers)
        Row {
            anchors.left: parent.left
            spacing: Tokens.spaceL
            Repeater {
                model: [
                    { color: Tokens.keyRed, label: qsTr("Record"), ready: TimerBook.loaded },
                    { color: Tokens.keyGreen, label: qsTr("Remind"), ready: TimerBook.loaded },
                    { color: Tokens.keyYellow, label: qsTr("Lists"), ready: true },
                    { color: Tokens.keyBlue, label: qsTr("+1 day"), ready: true },
                ]
                delegate: Row {
                    required property var modelData
                    spacing: Tokens.spaceS
                    opacity: modelData.ready ? 1 : 0.45
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22; height: 22
                        radius: 6
                        color: parent.modelData.color
                    }
                    Text {
                        text: parent.modelData.label
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                    }
                }
            }
        }
    }

    // ---- Grid ----
    Item {
        id: grid
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Tokens.safeX
        anchors.rightMargin: Tokens.safeX
        anchors.top: parent.top
        anchors.topMargin: 540
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY

        readonly property int channelWidth: 300
        readonly property int gap: 12
        readonly property real slotsWidth: width - channelWidth - gap
        readonly property int rowHeight: 80

        // x of time t inside the slots area, mirrored by hand in Arabic
        // (plain x positions do not mirror like anchors do).
        function xOf(t) {
            const x = (t - guide.windowStart) / guide.windowSeconds * slotsWidth
            return Math.max(0, Math.min(slotsWidth, x))
        }
        function placeX(start, width) {
            const x = xOf(start)
            return Language.rtl ? slotsWidth - x - width : x
        }

        // Time ruler: four half-hour marks.
        Item {
            id: ruler
            visible: guide.channels.count > 0
            anchors.left: parent.left
            anchors.leftMargin: grid.channelWidth + grid.gap
            anchors.right: parent.right
            height: Tokens.textSmall * 1.6
            Repeater {
                model: 4
                delegate: Text {
                    required property int index
                    readonly property real slot: guide.windowStart + index * guide.slotSeconds
                    // Day name on the first slot of a later day, and on each midnight
                    readonly property bool showDay: slot >= guide.tomorrow
                        && (index === 0 || new Date(slot * 1000).getHours() === 0 && new Date(slot * 1000).getMinutes() === 0)
                    x: grid.placeX(slot, width)
                    text: guide.time(slot) + (showDay ? "  " + guide.day(slot) : "")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                }
            }
        }

        ListView {
            id: rows
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: ruler.bottom
            anchors.topMargin: Tokens.spaceS
            height: guide.visibleRows * (grid.rowHeight + spacing) - spacing
            spacing: 10
            clip: true
            interactive: false
            keyNavigationEnabled: false
            highlightMoveDuration: Tokens.motionFast
            highlightRangeMode: ListView.ApplyRange
            preferredHighlightBegin: 0
            preferredHighlightEnd: height
            currentIndex: guide.row
            model: guide.channels
            // Rows that leave the screen are filled with the next channel instead of built again,
            // and none are built ahead in the background (see the channel list).
            reuseItems: true
            cacheBuffer: 0
            // Only rows on screen are built, so big bouquets stay smooth.
            delegate: Item {
                id: line
                required property var modelData
                required property int index
                // Changes only when this channel's programmes really change: new guide data for other
                // channels (or the same data again) used to rebuild every block of every row.
                property var programmes: []
                readonly property var fresh: guide.programmesOf(modelData.ref)
                onFreshChanged: if (!guide.sameProgrammes(fresh, programmes)) programmes = fresh
                Component.onCompleted: programmes = fresh
                width: rows.width
                height: grid.rowHeight

                Rectangle {
                    id: channelCell
                    anchors.left: parent.left
                    width: grid.channelWidth
                    height: parent.height
                    radius: Tokens.radiusM
                    color: line.index === guide.row ? Tokens.surface2 : Tokens.surfaceSolid
                    ChannelLogo {
                        id: picon
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceS
                        anchors.verticalCenter: parent.verticalCenter
                        width: 76
                        height: 46
                        name: line.modelData.name
                        picon: line.modelData.picon || ""
                        textSize: Tokens.textSmall - 6
                    }
                    Text {
                        anchors.left: picon.right
                        anchors.leftMargin: Tokens.spaceS
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceS
                        anchors.verticalCenter: parent.verticalCenter
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                        text: (line.modelData.number > 0 ? line.modelData.number + "  " : "") + line.modelData.name
                              + ((line.modelData.iptv ? Backend.iptvPlaying.state === "playing" && Backend.iptvPlaying.ref === line.modelData.ref
                                                       : Backend.currentRef === line.modelData.ref) ? "  •" : "")
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        font.weight: Tokens.weightMedium
                    }
                }

                Item {
                    id: slots
                    anchors.left: channelCell.right
                    anchors.leftMargin: grid.gap
                    anchors.right: parent.right
                    height: parent.height
                    clip: true

                    Rectangle {
                        id: emptyRow
                        // Focused like a programme block, so the viewer can see where they are.
                        readonly property bool focused: line.index === guide.row
                        anchors.fill: parent
                        visible: !guide.onScreen(line.programmes)
                        radius: Tokens.radiusM
                        color: focused ? Tokens.focusRing : guide.fade(Tokens.surface, 0.5)
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            // asked only for a row without programmes (it reads the box's now/next)
                            text: emptyRow.visible ? guide.emptyText(line.modelData) : ""
                            color: emptyRow.focused ? Tokens.background : Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }

                    Repeater {
                        model: line.programmes
                        delegate: Rectangle {
                            id: block
                            required property var modelData
                            readonly property bool focused: line.index === guide.row
                                                            && guide.focusedProgramme.start === modelData.start
                            readonly property bool onNow: modelData.start <= guide.now && guide.now < modelData.end
                            // The programme has a timer: a small mark in the corner
                            readonly property var timer: TimerBook.forProgramme(line.modelData.ref, modelData.start, modelData.end)
                            // 4 px gap between neighbours.
                            width: Math.max(0, grid.xOf(modelData.end) - grid.xOf(modelData.start) - 4)
                            x: grid.placeX(modelData.start, width + 4)
                            height: parent.height
                            radius: Tokens.radiusM
                            visible: width > 0
                            color: focused ? Tokens.focusRing : onNow ? Tokens.surface2 : Tokens.surfaceSolid
                            TimerMark {
                                id: timerMark
                                visible: block.timer !== null && block.width > 80
                                anchors.right: parent.right
                                anchors.rightMargin: 14
                                anchors.top: parent.top
                                anchors.topMargin: 12
                                size: 26
                                remind: visible && block.timer.kind === "remind"
                                tone: !remind ? Tokens.rec : block.focused ? Tokens.background : Tokens.accentHi
                            }
                            Column {
                                anchors.fill: parent
                                anchors.leftMargin: Tokens.spaceM
                                anchors.rightMargin: timerMark.visible ? 52 : Tokens.spaceM
                                anchors.topMargin: Tokens.spaceXS
                                Text {
                                    anchors.left: parent.left
                                    width: parent.width
                                    horizontalAlignment: Text.AlignLeft
                                    elide: Text.ElideRight
                                    text: block.modelData.title
                                    color: block.focused ? Tokens.background : Tokens.textPrimary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textBody
                                }
                                Text {
                                    anchors.left: parent.left
                                    width: parent.width
                                    horizontalAlignment: Text.AlignLeft
                                    elide: Text.ElideRight
                                    text: guide.time(block.modelData.start) + " – " + guide.time(block.modelData.end)
                                    color: block.focused ? guide.fade(Tokens.background, 0.7) : Tokens.textSecondary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textSmall
                                }
                            }
                        }
                    }
                }
            }
        }

        // Orange line at the current time: a dot under the ruler, then behind the rows,
        // so it shows between rows and in empty ones but never crosses a title or time.
        Rectangle {
            id: nowLine
            z: -1
            visible: guide.now >= guide.windowStart && guide.now < guide.windowEnd && guide.channels.count > 0
            x: grid.channelWidth + grid.gap + grid.placeX(guide.now, width)
            y: ruler.y + ruler.height - Tokens.spaceXS
            width: 3
            height: rows.y + rows.height - y
            radius: 2
            color: Tokens.live
        }
        Rectangle {
            visible: nowLine.visible
            width: Tokens.spaceS
            height: width
            radius: width / 2
            x: nowLine.x + nowLine.width / 2 - width / 2
            y: nowLine.y - height / 2
            color: Tokens.live
        }

        Text {
            anchors.centerIn: rows
            visible: guide.channels.count === 0
            text: guide.iptv ? (guide.iptvChannels.loading ? qsTr("Loading…") : qsTr("This list is empty. Press Yellow to pick another list."))
                  : guide.bouquets.length > 0 ? qsTr("This list is empty. Press Yellow to pick another list.")
                  : Backend.unreachable ? qsTr("Channels appear when the box answers.") : qsTr("Loading channels…")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSubtitle
        }
    }

    // ---- Yellow: list picker, a panel on the end side over the guide ----
    Rectangle {
        anchors.fill: parent
        visible: guide.pickerOpen
        color: guide.fade(Tokens.background, 0.55)
    }
    Rectangle {
        id: pickerPanel
        visible: guide.pickerOpen
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 680
        color: Tokens.surfaceSolid
        Text {
            id: pickerTitle
            anchors.left: parent.left
            anchors.leftMargin: Tokens.spaceXL
            anchors.top: parent.top
            anchors.topMargin: Tokens.safeY
            text: qsTr("Lists")
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textHeading
            font.weight: Tokens.weightSemibold
        }
        ListView {
            id: picker
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: Tokens.spaceL
            anchors.rightMargin: Tokens.spaceL
            anchors.top: pickerTitle.bottom
            anchors.topMargin: Tokens.spaceM
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Tokens.safeY
            clip: true
            interactive: false
            highlightMoveDuration: Tokens.motionFast
            preferredHighlightBegin: height / 2 - 40
            preferredHighlightEnd: height / 2 + 40
            highlightRangeMode: ListView.ApplyRange
            model: guide.pickerLists
            section.property: "source"
            section.delegate: Text {
                required property string section
                width: picker.width
                leftPadding: Tokens.spaceM
                topPadding: Tokens.spaceM
                bottomPadding: Tokens.spaceXS
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                text: section
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                font.weight: Tokens.weightMedium
            }
            delegate: Rectangle {
                id: pickRow
                required property var modelData
                required property int index
                readonly property bool current: ListView.isCurrentItem
                width: picker.width
                height: 64
                radius: Tokens.radiusM
                color: current ? Tokens.textPrimary : "transparent"
                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    anchors.right: shownMark.left
                    anchors.rightMargin: Tokens.spaceS
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                    text: pickRow.modelData.name || ""
                    color: pickRow.current ? Tokens.background : Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                }
                Rectangle {
                    id: shownMark   // the list on screen now
                    anchors.right: parent.right
                    anchors.rightMargin: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    width: 12
                    height: 12
                    radius: 6
                    visible: guide.isShown(pickRow.modelData)
                    color: pickRow.current ? Tokens.background : Tokens.accentHi
                }
            }
        }
    }

    Text {
        id: notice
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.bottom: grid.top
        anchors.bottomMargin: Tokens.spaceL
        visible: noticeTimer.running
        width: Math.min(implicitWidth, 1100)
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignRight
        color: Tokens.warn
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
    }
    Timer {
        id: noticeTimer
        interval: 5000
    }

    // Record and Remind: asks, and shows the box's answer
    TimerWindow { id: timerWindow }
    property alias timerWindow: timerWindow   // the screen tour checks it

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (timerWindow.handle(action)) {
            event.accepted = true
            return
        }
        if (timerWindow.shown)
            return   // Power and volume go to Main
        if (pickerOpen) {
            if (action === "up" || action === "down")
                picker.currentIndex = Math.max(0, Math.min(pickerLists.length - 1, picker.currentIndex + (action === "up" ? -1 : 1)))
            else if (action === "channelUp" || action === "channelDown")
                picker.currentIndex = Math.max(0, Math.min(pickerLists.length - 1, picker.currentIndex + (action === "channelUp" ? -8 : 8)))
            else if (action === "ok")
                pick(pickerLists[picker.currentIndex])
            else if (action === "yellow" || action === "back")
                pick(null)
            event.accepted = true   // the guide below waits
            return
        }
        // Arabic is mirrored, so Left/Right follow what the viewer sees.
        const forward = (action === "right") !== Language.rtl
        if (action === "left" || action === "right") {
            step(forward)
        } else if (action === "up" || action === "down") {
            moveRow(action === "up" ? -1 : 1)
        } else if (action === "channelUp" || action === "channelDown") {
            moveRow(action === "channelUp" ? -visibleRows : visibleRows)
        } else if (action === "blue") {
            moveCursor(cursor + 86400)
        } else if (action === "yellow") {
            openPicker()
        } else if (action === "ok") {
            const p = focusedProgramme
            if (focusedChannel.iptv && p.start !== undefined && p.start <= now && now < p.end) {
                guide.playWanted = focusedChannel.ref
                if (!Session.playIptv(focusedChannel, listFilter, listGroup, row))
                    showNotice(words.playErrorText("no answer"))
            } else if (focusedChannel.ref && p.start !== undefined && p.start <= now && now < p.end) {
                Session.zapBouquetId = guide.bouquet.id
                Backend.zap(focusedChannel.ref)
                openScreen("Watch")
            } else if (p.start !== undefined && p.start > now) {
                timerWindow.openProgramme("remind", focusedChannel, p)
            }
        } else if (action === "red" || action === "green") {
            if (focusedChannel.ref)
                timerWindow.openProgramme(action === "red" ? "record" : "remind", focusedChannel, focusedProgramme)
        } else if (action === "guide") {
            // already here
        } else {
            return   // Back and developer keys go to Main
        }
        event.accepted = true
    }

    // Start on the channel playing now, at the current time.
    Component.onCompleted: {
        if (Backend.iptvAvailable)
            Backend.loadIptvAccounts()
        openOnPlaying()
        cursor = now
    }
}
