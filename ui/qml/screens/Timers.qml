import QtQuick
import NoNameOS

// Settings > Recordings & media > Timers (DECISIONS "Timers"; docs/mockups/timers-list.png): Enigma2's own
// timers, recordings and reminders, in groups (recording now, coming up, turned off, finished) with the details of
// the one in focus beside them. Enigma2 keeps them and does the work; this screen shows and asks.
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)

    property real now: Date.now() / 1000
    Timer {
        interval: 10000
        running: true
        repeat: true
        onTriggered: page.now = Date.now() / 1000
    }

    // An IPTV recording that is due but gets no data is not "recording now"
    function group(t) { return TimerBook.failing(t) ? 1 : t.state === "running" ? 0 : t.state === "off" ? 3 : t.state === "done" ? 4 : 2 }
    readonly property var groupNames: [qsTr("Recording now"), qsTr("Not recording"), qsTr("Coming up"), qsTr("Turned off"), qsTr("Finished")]
    // The rows in order; `first` starts a group
    readonly property var rows: {
        const sorted = Array.from(TimerBook.all).map(t => ({ t: t, g: group(t) }))
        sorted.sort((a, b) => a.g - b.g || (a.g === 4 ? b.t.begin - a.t.begin : a.t.begin - b.t.begin))
        return sorted.map((r, i) => ({ t: r.t, g: r.g, first: i === 0 || sorted[i - 1].g !== r.g }))
    }
    readonly property var current: rows.length > 0 ? (rows[Math.max(0, Math.min(list.currentIndex, rows.length - 1))]).t : null

    // The list is read again when anything changes: stay on the same timer, else near it
    property string keptId: ""
    property int keptIndex: 0
    function keep() {
        keptIndex = Math.max(0, list.currentIndex)
        keptId = current ? current.id : ""
    }
    onRowsChanged: restore.restart()   // after the list has taken the new rows
    Timer {
        id: restore
        interval: 0
        onTriggered: {
            const at = page.rows.findIndex(r => r.t.id === page.keptId)
            list.currentIndex = Math.max(0, Math.min(page.rows.length - 1, at >= 0 ? at : page.keptIndex))
            page.keep()
        }
    }

    // One just added gets the focus
    Connections {
        target: Backend
        function onTimerDone(what, ok, answer) {
            if (ok && what === "add" && answer.timer)
                page.keptId = answer.timer.id
        }
    }

    Component.onCompleted: {
        Backend.loadTimers()
        iptvAround()   // asks for the list, for Add
    }

    ScreenFrame {
        anchors.fill: parent
        background: "dimmed"
        showLogo: false
        crumb: qsTr("Settings › Recordings & media")
        title: qsTr("Timers")
        hints: {
            const t = page.current, keys = [], busy = !!t && (t.state === "running" || t.state === "prepared")
            if (t && t.state !== "done")
                keys.push(["OK", qsTr("Change")])
            if (t)
                keys.push(["", qsTr("Delete"), Tokens.keyRed])
            if (TimerBook.loaded)
                keys.push(["", qsTr("Add"), Tokens.keyGreen])
            if (t && t.state !== "done" && !busy)
                keys.push(["", t.state === "off" ? qsTr("Turn on") : qsTr("Turn off"), Tokens.keyYellow])
            return keys.concat([[qsTr("Back"), qsTr("Settings")]])
        }

        Column {
            visible: page.rows.length === 0
            anchors.centerIn: parent
            width: 940
            spacing: Tokens.spaceM
            TimerMark {
                visible: TimerBook.loaded
                anchors.horizontalCenter: parent.horizontalCenter
                size: 84
                tone: Tokens.textSecondary
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: TimerBook.loaded ? qsTr("No timers yet") : qsTr("Loading…")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle
                font.weight: Tokens.weightSemibold
            }
            Text {
                visible: TimerBook.loaded
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                lineHeight: 1.25
                text: qsTr("In the Guide, press Red on a programme to record it, or Green to be reminded. Green here adds a timer by hand.")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
            }
        }

        ListView {
            id: list
            visible: count > 0
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1140
            clip: true
            model: page.rows
            currentIndex: 0
            highlightMoveDuration: Tokens.motionFast
            preferredHighlightBegin: 0
            preferredHighlightEnd: height
            highlightRangeMode: ListView.ApplyRange
            boundsBehavior: Flickable.StopAtBounds
            delegate: Item {
                id: row
                required property var modelData
                required property int index
                readonly property var t: modelData.t
                readonly property bool inFocus: page.activeFocus && ListView.isCurrentItem
                readonly property bool quiet: t.state === "off" || t.state === "done"
                width: list.width
                height: (modelData.first ? 48 : 0) + 110
                Text {
                    visible: row.modelData.first
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    anchors.top: parent.top
                    anchors.topMargin: 8
                    text: page.groupNames[row.modelData.g]
                    color: Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    font.weight: Tokens.weightMedium
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: Language.rtl ? 0 : 2
                }
                Focusable {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: Tokens.spaceS
                    anchors.rightMargin: Tokens.spaceS
                    anchors.bottomMargin: 4
                    height: 94
                    radius: Tokens.radiusM
                    focusScale: 1.01
                    focused: row.inFocus
                    Rectangle {
                        anchors.fill: parent
                        radius: Tokens.radiusM
                        color: row.inFocus ? Tokens.surface2 : Tokens.withAlpha(Tokens.surface2, row.quiet ? 0.25 : 0.5)
                    }
                    Item {
                        anchors.fill: parent
                        opacity: row.quiet && !row.inFocus ? 0.65 : 1
                        TimerMark {
                            id: mark
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            size: 30
                            remind: row.t.kind === "remind"
                            tone: row.quiet ? Tokens.textSecondary : remind ? Tokens.accentHi : Tokens.rec
                        }
                        ChannelLogo {
                            id: logo
                            anchors.left: mark.right
                            anchors.leftMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            width: 104
                            height: 62
                            name: row.t.channel
                            picon: Backend.revision < 0 || Backend.iptvRevision < 0 ? "" : TimerBook.picon(row.t.ref)
                        }
                        Column {
                            anchors.left: logo.right
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: chip.visible ? chip.left : parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                horizontalAlignment: Text.AlignLeft
                                text: TimerBook.name(row.t)
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                                font.weight: Tokens.weightMedium
                            }
                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                horizontalAlignment: Text.AlignLeft
                                text: TimerBook.whenText(row.t) + "  ·  " + TimerBook.own(row.t.channel)
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                        }
                        StatusLabel {
                            id: chip
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            readonly property bool failing: TimerBook.failing(row.t)
                            strong: row.t.state === "running" && row.t.kind === "record" && !row.t.problem
                            text: strong ? qsTr("Recording") : failing ? qsTr("Not recording") : row.t.problem ? qsTr("Starting…")
                                : row.t.late ? (row.t.state === "done" ? qsTr("Nothing recorded") : qsTr("Not recording"))
                                : row.t.state === "off" ? qsTr("Off")
                                : row.t.repeated ? TimerBook.repeatText(row.t.repeated)
                                : row.t.kind === "remind" ? qsTr("Reminder") : ""
                            tone: strong ? Tokens.rec : row.t.late || failing ? Tokens.warn
                                : row.t.kind === "remind" && !row.quiet ? Tokens.accentHi : Tokens.textSecondary
                        }
                    }
                }
            }
        }

        // ---- Details of the timer in focus ----
        Rectangle {
            visible: list.visible
            anchors.left: list.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: 6
            height: details.implicitHeight + 2 * 40
            radius: Tokens.radiusL
            color: Tokens.surface
            border.color: Tokens.line
            Column {
                id: details
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 40
                spacing: Tokens.spaceM
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                    text: page.current ? TimerBook.name(page.current) : ""
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSubtitle + 4
                    font.weight: Tokens.weightSemibold
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    text: page.current ? TimerBook.stateText(page.current, page.now) : ""
                    color: !page.current || page.current.state === "off" || page.current.state === "done" ? Tokens.textSecondary
                         : page.current.late || TimerBook.failing(page.current) ? Tokens.warn : page.current.state === "running" ? Tokens.rec : Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                Repeater {
                    model: {
                        const t = page.current
                        if (!t)
                            return []
                        const facts = [[qsTr("Channel"), t.channel], [qsTr("When"), TimerBook.whenText(t)],
                                       [qsTr("Repeat"), TimerBook.repeatText(t.repeated)]]
                        if (t.state === "done")
                            return facts
                        facts.push(t.kind === "record" ? [qsTr("Space for recordings"), TimerBook.spaceText()]
                                                       : [qsTr("If the box is in standby"), t.wake ? qsTr("Wake up") : qsTr("Stay in standby")])
                        return facts
                    }
                    delegate: Column {
                        id: fact
                        required property var modelData
                        required property int index
                        readonly property bool space: index === 3 && !!page.current && page.current.kind === "record"
                        width: details.width
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            text: fact.modelData[0]
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            text: fact.modelData[1]
                            color: fact.space && (TimerBook.lowSpace || TimerBook.drive.state === "none") ? Tokens.warn : Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                }
            }
        }
    }

    TimerWindow { id: timerWindow }
    property alias timerWindow: timerWindow   // the screen tour checks it

    // By hand: the channels of the list watched last, else of the first list with channels to record
    function add() {
        const list = [Session.zapBouquetId, Session.startBouquet.id].concat(Session.shownBouquets.map(b => b.id))
                         .find(id => id && Array.from(Backend.channels(id)).some(timerWindow.recordable)) || ""
        const listName = (Session.shownBouquets.find(b => b.id === list) || ({})).name || ""
        const channels = iptvAround().concat(Array.from(list !== "" ? Backend.channels(list) : [])
                                             .map(c => ({ ref: c.ref, name: c.name, picon: c.picon, list: listName })))
        timerWindow.openNew(channels, channels.findIndex(c => c.ref === (Backend.iptvPlaying.ref || Backend.currentRef)))
    }
    // An IPTV channel is being watched: the channels around it in the list it was played from come first
    function iptvAround() {
        const now = Backend.iptvPlaying, zap = Session.iptvZap, size = Backend.iptvPageSize
        if (!now.key)
            return []
        const listName = qsTr("IPTV") + " · " + (now.accountName || "")
        const page = zap.account === now.account && zap.key === now.key && zap.row >= 0
                   ? Array.from(Backend.iptvChannelPage(zap.account, zap.filter, zap.group, Math.floor(zap.row / size) * size))
                   : Array.from(Backend.iptvChannelPage(now.account, "all", "", 0))   // after a restart, or from a Home tile
        return (page.some(c => c.key === now.key) ? page : [now].concat(page))
               .map(c => ({ ref: "iptv:" + now.account + ":" + c.key, name: c.name, picon: c.logo || c.picon || "", list: listName }))
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (timerWindow.handle(action)) {
            event.accepted = true
            return
        }
        if (timerWindow.shown)
            return   // Power and volume go to Main
        const t = current
        if (action === "green") {
            add()
        } else if (t && action === "ok") {
            timerWindow.openTimer(t)
        } else if (t && action === "red") {
            timerWindow.askDelete(t)
        } else if (t && action === "yellow" && t.state !== "done") {
            if (t.state === "running" || t.state === "prepared")
                timerWindow.openTimer(t)   // it records: stop or delete it there
            else
                timerWindow.turn(t, t.state === "off")
        }
        if (["ok", "red", "green", "yellow"].includes(action)) {
            event.accepted = true
            return
        }
        const step = { up: -1, down: 1, channelUp: -6, channelDown: 6 }[action]
        if (step === undefined)
            return   // Back goes to Main, which returns to Settings
        list.currentIndex = Math.max(0, Math.min(rows.length - 1, list.currentIndex + step))
        keep()
        event.accepted = true
    }
}
