import QtQuick
import NoNameOS

// Recordings (DECISIONS "Recordings"; docs/mockups/recordings-list.png): the TV recordings on the box's drives, what
// is being recorded first, then the newest, with the details of the one in focus and the free space beside them.
// Opens from Home and from Settings > Recordings & media. OK opens one, Play plays it at once: Enigma2's own player
// (a handover), which comes straight back here. Red deletes into "Recently deleted" (Blue: the same list with what is
// there; docs/mockups/recordings-deleted.png), where OK restores and Red deletes for good.
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)

    readonly property var box: Backend.recordings
    readonly property var drive: box.drive || ({})
    readonly property bool fromSettings: Session.settingsReturn.category !== undefined
    property string sort: Settings.value("recordingsSort", "newest")

    // "Recently deleted" instead of the recordings
    property bool trash: false
    property string leftId: ""   // the recording in focus before
    function showTrash(on) {
        if (on)
            leftId = keptId
        keptId = on ? "" : leftId
        keptIndex = 0
        trash = on
    }

    // ---- The rows in order; `first` starts a group ----
    readonly property var groupNames: [qsTr("Recording now"), qsTr("This week"), qsTr("Earlier"), qsTr("By title")]
    readonly property var deleted: Array.from(box.deleted || []).map(r => Object.assign({}, r, { goes: r.until, until: 0 }))
    readonly property var rows: {
        if (trash)
            return deleted.map(r => ({ r: r, g: 0, first: false }))
        const week = TimerBook.midnight(-6), byTitle = sort === "title"
        const sorted = Array.from(box.recordings || []).map(r => ({ r: r, g: r.until > 0 ? 0 : byTitle ? 3 : r.begin >= week ? 1 : 2 }))
        const fails = s => s.g === 0 && TimerBook.failing(s.r) ? 1 : 0
        sorted.sort((a, b) => a.g - b.g || fails(a) - fails(b) || (byTitle ? a.r.name.localeCompare(b.r.name) : 0) || b.r.begin - a.r.begin)
        return sorted.map((s, i) => ({ r: s.r, g: s.g, first: i === 0 || sorted[i - 1].g !== s.g || fails(sorted[i - 1]) !== fails(s) }))
    }
    readonly property var current: rows.length > 0 ? rows[Math.max(0, Math.min(list.currentIndex, rows.length - 1))].r : null

    // The list is read again when a recording starts or ends: stay on the same one, else near it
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
            const at = page.rows.findIndex(row => row.r.id === page.keptId)
            list.currentIndex = Math.max(0, Math.min(page.rows.length - 1, at >= 0 ? at : page.keptIndex))
            page.keep()
        }
    }

    // ---- Asking the box: it reads the drives in the background, so ask again until it is done ----
    Component.onCompleted: Backend.loadRecordings(true)
    Timer {
        interval: page.box.silent ? 5000 : 400
        running: page.box.reading === true
        repeat: true
        onTriggered: Backend.loadRecordings(false)
    }
    Connections {
        target: Backend
        function onTimersChanged() { Backend.loadRecordings(true) }
        // Enigma2's player: the window goes, and back here the list shows how far it was watched
        function onHandoverChanged() {
            if (Backend.handoverScreen === "player")
                win.close()
            else if (Backend.handoverScreen === "")
                Backend.loadRecordings(true)
        }
        function onHandoverFailed(screen, error) {
            if (screen === "player" && win.shown)
                page.playProblem(error)
        }
        function onRecordingDone(what, id, error) { page.requestDone(what, id, error) }
        function onRecordingInfo(id, text) {
            const known = Object.assign({}, page.texts)
            known[id] = text
            page.texts = known
        }
    }

    // The guide text of the one in focus, once the viewer rests on it
    property var texts: ({})
    readonly property string currentId: current ? current.id : ""
    onCurrentIdChanged: textWait.restart()
    Timer {
        id: textWait
        interval: 250
        onTriggered: {
            if (!page.trash && page.currentId !== "" && page.texts[page.currentId] === undefined)
                Backend.loadRecordingInfo(page.currentId)
        }
    }

    // ---- One recording, and playing it ----
    function canContinue(r) { return r.position >= 10 && (r.until > 0 || watched(r) !== 1) }
    function playButtons(r) {
        return (canContinue(r) ? [{ key: "continue", label: qsTr("Continue from %1").arg(positionText(r.position)) },
                                  { key: "start", label: qsTr("Play from the start") }]
                               : [{ key: "start", label: watched(r) === 1 ? qsTr("Play from the start") : qsTr("Play") }])
               .concat([{ key: "ask", label: r.until > 0 ? qsTr("Stop or delete") : qsTr("Delete") }])
    }
    function play(fromStart) {
        win.problem = ""
        win.waiting = true
        if (!Backend.playRecording(win.recording.id, fromStart))
            playProblem("no answer")
    }
    function playProblem(error) {
        const gone = error === "recording not found"
        win.waiting = false
        win.problem = gone ? qsTr("This recording is no longer on the drive.")
            : error === "busy" ? qsTr("Another Enigma2 screen is still open. Try again in a moment.")
            : error === "could not open" ? qsTr("The box could not play this recording. Try again in a moment.")
            : qsTr("The box did not answer. Try again in a moment.")
        win.choose(gone ? [{ key: "close", label: qsTr("Close") }] : playButtons(win.recording))
        if (gone)
            Backend.loadRecordings(true)
    }

    // ---- Deleting, stopping, restoring: always asked first, "keep" in focus (only restoring is not) ----
    function askDelete(r) {
        if (r.until > 0)
            win.ask(r, qsTr("Still recording"),
                    r.tight ? qsTr("The drive has little space left: once deleted, it may soon be erased for good.") : "",
                    qsTr("Deleting stops the recording now. The rest of the programme will not be recorded."),
                    [{ key: "close", label: qsTr("Keep recording") }, { key: "stop", label: qsTr("Stop, keep the file") }, { key: "stopDelete", label: qsTr("Stop and delete") }])
        else
            win.ask(r, qsTr("Delete this recording?"), r.tight
                    ? qsTr("It moves to Recently deleted. The drive has little space left, so it may be erased for good after the next recording.")
                    : qsTr("It moves to Recently deleted. You can restore it from there for %n day(s), unless the drive needs the space sooner.", "", box.days || 0),
                    "", [{ key: "close", label: qsTr("Keep") }, { key: "delete", label: qsTr("Delete") }])
    }
    function askErase(r) {
        win.ask(r, qsTr("Delete for good?"), qsTr("It cannot be restored after that."), "",
                [{ key: "close", label: qsTr("Keep") }, { key: "erase", label: qsTr("Delete for good") }])
    }
    property var pending: null   // what the box is doing: { what, r }
    function request(what, r, stop) {
        pending = { what: what, r: r }
        win.problem = ""
        win.waiting = win.shown
        slow.restart()
        if (!Backend.recordingRequest(what, r.id, stop))
            requestDone(what, r.id, "no answer")
    }
    Timer {   // a disk that sleeps needs some seconds; a network drive may never answer
        id: slow
        interval: 20000
        onTriggered: page.requestProblem("slow")
    }
    function requestDone(what, id, error) {
        const ours = pending && pending.what === what && pending.r.id === id
        if (ours && error !== "" && error !== "not running") {
            requestProblem(error)
        } else if (ours) {
            slow.stop()
            pending = null
            win.close()
            toast.show(what === "delete" ? qsTr("Moved to Recently deleted") : what === "restore" ? qsTr("Back in your recordings")
                       : what === "erase" ? qsTr("Deleted for good") : qsTr("Stopped. What was recorded so far is kept."), false)
        }
        Backend.loadRecordings(true)
    }
    function requestProblem(error) {
        const r = pending.r
        slow.stop()
        pending = null   // a late answer still reads the list again
        if (error === "drive full")   // no room even for the folder of the deleted ones
            return win.ask(r, qsTr("Delete for good?"), qsTr("The drive is completely full, so there is no room for Recently deleted. It cannot be restored after that."), "",
                           [{ key: "close", label: qsTr("Keep") }, { key: "erase", label: qsTr("Delete for good") }])
        if (!win.shown)
            win.open(r, [{ key: "close", label: qsTr("Close") }])
        win.waiting = false
        win.answer = ""
        win.choose([{ key: "close", label: qsTr("Close") }])
        win.problem = error === "recording not found" ? qsTr("This recording is no longer on the drive.")
            : error === "busy" ? qsTr("The box is still busy with another recording. Try again in a moment.")
            : error === "recording now" ? qsTr("This recording is still running. Nothing was deleted.")
            : error === "not stopped" ? qsTr("The recording could not be stopped. Nothing was deleted.")
            : error === "failed" ? qsTr("The drive did not allow it. Check that it is connected and not write-protected.")
            : error === "slow" ? qsTr("The drive has not answered yet. The list will show whether it worked.")
            : qsTr("The box did not answer. Try again in a moment.")
    }

    // ---- In words ----
    function daysLeft(r) { return Math.max(0, Math.min(box.days || 0, Math.ceil((r.goes - Date.now() / 1000) / 86400))) }
    function daysText(r) { return daysLeft(r) > 0 ? qsTr("%n day(s) left", "", daysLeft(r)) : qsTr("Soon", "a deleted recording is erased soon") }
    function erasedText(r) {
        return r.tight ? qsTr("The drive has little space left: it may be erased after the next recording.")
             : daysLeft(r) > 0 ? qsTr("Erased in %n day(s), or sooner when the drive needs space.", "", daysLeft(r))
             : qsTr("Erased after the next recording.")
    }
    function dateText(seconds) {
        const year = new Date(seconds * 1000).getFullYear()
        return TimerBook.dayText(seconds) + (year !== new Date().getFullYear() ? " " + year : "")
    }
    function lengthText(r) {
        if (r.until > 0)
            return qsTr("%1 so far", "length of a recording that is running").arg(TimerBook.hoursText(Math.max(1, Math.round((Date.now() / 1000 - r.begin) / 60))))
        return r.length > 0 ? TimerBook.hoursText(Math.max(1, Math.round(r.length / 60))) : ""
    }
    // "24:10", "1:02:05"
    function positionText(seconds) {
        const h = Math.floor(seconds / 3600), m = Math.floor(seconds / 60) % 60, s = seconds % 60
        return TimerBook.ltr((h > 0 ? h + ":" + String(m).padStart(2, "0") : m) + ":" + String(s).padStart(2, "0"))
    }
    function timesText(r) {
        const from = TimerBook.clock(r.begin), to = r.until > 0 ? r.until : r.length > 0 ? r.begin + r.length : 0
        return dateText(r.begin) + "  " + TimerBook.ltr(to ? from + " – " + TimerBook.clock(to) : from)
    }
    function stateText(r) {
        const part = watched(r)
        return r.until > 0 && r.problem ? TimerBook.stateText(r, 0)   // an IPTV channel that sends nothing: why
             : r.until > 0 ? qsTr("Recording now, until %1").arg(TimerBook.ltr(TimerBook.clock(r.until)))
             : part === 1 ? qsTr("Watched") : part === 0 ? qsTr("Not watched yet") : qsTr("Watched up to %1").arg(positionText(r.position))
    }
    // How much was watched: 0 = nothing (Enigma2 also starts again below 10 s), 1 = to the end, -1 = some, length unknown
    function watched(r) {
        if (r.position < 10)
            return 0
        return r.length <= 0 ? -1 : r.position >= r.length * 0.95 ? 1 : r.position / r.length
    }
    function driveName() {
        const mount = drive.mount || ""
        return drive.network ? qsTr("Network drive") : mount.indexOf("/media/usb") === 0 ? qsTr("USB drive")
             : mount.indexOf("/media/hdd") === 0 ? qsTr("Hard disk") : mount.indexOf("/media/mmc") === 0 ? qsTr("Memory card") : qsTr("Drive")
    }
    readonly property bool lowSpace: drive.state === "ok" && drive.free < 2 * TimerBook.hourBytes
    function freeText() { return drive.state === "ok" ? qsTr("%1 free").arg(TimerBook.sizeText(drive.free)) : "" }
    function roomText() { return drive.state === "ok" ? qsTr("Room for about %1 in HD").arg(TimerBook.roomText(drive.free)) : "" }

    // Nothing to list: why, and what helps
    readonly property bool canOpenTrash: !trash && box.loaded === true && (rows.length > 0 || deleted.length > 0)
    readonly property string empty: rows.length > 0 ? "" : box.failed ? "noAnswer" : !box.loaded ? "loading" : trash ? "noDeleted"
        : drive.state === "none" ? "noDrive" : drive.state === "failed" || box.silent ? "silent" : "empty"
    // Height for the details above the drive's card, without their margins
    readonly property real panelSpace: list.height - driveCard.height - 20 - 6 - 2 * 36

    ScreenFrame {
        anchors.fill: parent
        background: "dimmed"
        showLogo: false
        crumb: page.trash ? qsTr("Recordings") : page.fromSettings ? qsTr("Settings › Recordings & media") : qsTr("Home")
        title: page.trash ? qsTr("Recently deleted") : qsTr("Recordings")
        hints: (page.empty === "loading" ? [] : page.empty !== "" ? [["OK", button.text]]
                : page.trash ? [["OK", qsTr("Restore")], ["", qsTr("Delete for good"), Tokens.keyRed]]
                : [["OK", qsTr("Details")], [qsTr("Play", "the key on the remote"), qsTr("Watch")], ["", qsTr("Delete"), Tokens.keyRed],
                   ["", page.sort === "title" ? qsTr("Newest first") : qsTr("Sort by title"), Tokens.keyYellow]])
               .concat(page.canOpenTrash ? [["", qsTr("Recently deleted"), Tokens.keyBlue]] : [])
               .concat([[qsTr("Back"), page.trash ? qsTr("Recordings") : page.fromSettings ? qsTr("Settings") : qsTr("Home")]])

        Column {
            visible: page.empty !== ""
            anchors.centerIn: parent
            width: 960
            spacing: Tokens.spaceM
            SettingsIcon {
                visible: page.empty !== "loading"
                anchors.horizontalCenter: parent.horizontalCenter
                width: 96
                height: 96
                kind: page.empty === "empty" || page.empty === "noDeleted" ? "record" : "drive"
                tone: Tokens.textSecondary
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: page.empty === "loading" ? qsTr("Loading…") : page.empty === "noDrive" ? qsTr("No drive connected")
                    : page.empty === "silent" ? qsTr("The drive does not answer") : page.empty === "noAnswer" ? qsTr("No answer from the box")
                    : page.empty === "noDeleted" ? qsTr("Nothing here")
                    : qsTr("No recordings yet")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle
                font.weight: Tokens.weightSemibold
            }
            Text {
                visible: text !== ""
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                lineHeight: 1.25
                text: page.empty === "noDrive" ? qsTr("Recordings are saved on a USB stick or a hard disk. Connect one to the box, then look again.")
                    : page.empty === "silent" ? qsTr("Check that it is connected and switched on.")
                    : page.empty === "noDeleted" ? qsTr("Recordings you delete wait here for %n day(s). Until then you can restore them.", "", page.box.days || 0)
                    : page.empty === "empty" ? qsTr("In the Guide, press Red on a programme to record it. On Home, the Record button records what is on now.") : ""
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
            }
            Item { width: 1; height: Tokens.spaceXS }
            PillButton {
                id: button
                visible: page.empty !== "loading"
                anchors.horizontalCenter: parent.horizontalCenter
                focused: visible && page.activeFocus
                text: page.empty === "empty" ? qsTr("Open the Guide") : page.empty === "noDeleted" ? qsTr("Back to the recordings") : qsTr("Look again")
            }
            Text {
                visible: page.empty === "empty" && page.drive.state === "ok"
                width: parent.width
                topPadding: Tokens.spaceS
                horizontalAlignment: Text.AlignHCenter
                text: page.driveName() + "  ·  " + page.freeText() + "  ·  " + page.roomText()
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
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
                readonly property var r: modelData.r
                readonly property bool inFocus: page.activeFocus && ListView.isCurrentItem
                readonly property bool live: r.until > 0
                readonly property bool failing: live && TimerBook.failing(r)
                readonly property real part: page.watched(r)
                width: list.width
                height: (modelData.first ? 48 : 0) + 110
                opacity: page.pending && page.pending.r.id === r.id ? 0.5 : 1
                Text {
                    visible: row.modelData.first
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    anchors.top: parent.top
                    anchors.topMargin: 8
                    text: row.failing ? qsTr("Not recording") : page.groupNames[row.modelData.g]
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
                        color: row.inFocus ? Tokens.surface2 : Tokens.withAlpha(Tokens.surface2, row.part === 1 && !page.trash ? 0.25 : 0.5)
                    }
                    Item {
                        anchors.fill: parent
                        opacity: row.part === 1 && !row.live && !row.inFocus && !page.trash ? 0.65 : 1
                        ChannelLogo {
                            id: logo
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            width: 104
                            height: 62
                            name: row.r.channel || "TV"
                            picon: Backend.revision < 0 || Backend.iptvRevision < 0 ? "" : TimerBook.picon(row.r.ref)
                        }
                        Column {
                            anchors.left: logo.right
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: end.left
                            anchors.rightMargin: end.width > 0 ? Tokens.spaceM : 0
                            anchors.verticalCenter: parent.verticalCenter
                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                horizontalAlignment: Text.AlignLeft
                                text: row.r.name
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                                font.weight: Tokens.weightMedium
                            }
                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                horizontalAlignment: Text.AlignLeft
                                text: [page.dateText(row.r.begin) + "  " + TimerBook.ltr(TimerBook.clock(row.r.begin)), page.lengthText(row.r),
                                       row.r.channel ? TimerBook.own(row.r.channel) : ""].filter(t => t !== "").join("  ·  ")
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                        }
                        // New, watched, or how far; of a deleted one how long it stays
                        Item {
                            id: end
                            readonly property bool line: !page.trash && !row.live && row.part > 0 && row.part < 1
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            width: line ? 150 : chip.text !== "" ? chip.width : 0
                            height: 40
                            ProgressLine {
                                visible: end.line
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width
                                value: row.part
                                fill: Tokens.accentHi
                            }
                            StatusLabel {
                                id: chip
                                strong: row.live && !row.r.problem
                                text: page.trash ? page.daysText(row.r) : row.failing ? qsTr("Not recording") : row.live && row.r.problem ? qsTr("Starting…")
                                    : row.live ? qsTr("Recording") : row.part === 1 ? qsTr("Watched") : row.part === 0 ? qsTr("New") : ""
                                tone: page.trash ? (row.r.tight || page.daysLeft(row.r) < 2 ? Tokens.warn : Tokens.textSecondary)
                                    : row.failing ? Tokens.warn : row.live ? Tokens.rec : row.part === 1 ? Tokens.textSecondary : Tokens.accentHi
                            }
                        }
                    }
                }
            }
        }

        // ---- The recording in focus ----
        Rectangle {
            id: panel
            visible: list.visible
            anchors.left: list.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: 6
            height: details.implicitHeight + 2 * 36
            radius: Tokens.radiusL
            color: Tokens.surface
            border.color: Tokens.line
            Column {
                id: details
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 36
                spacing: 20
                Text {
                    id: headline
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    text: page.current ? page.current.name : ""
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSubtitle + 4
                    font.weight: Tokens.weightSemibold
                }
                Text {
                    id: stateLine
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    text: !page.current ? "" : page.trash ? page.erasedText(page.current) : page.stateText(page.current)
                    color: page.trash || page.current && page.current.until > 0 && TimerBook.failing(page.current) ? Tokens.warn
                         : page.current && page.current.until > 0 ? Tokens.rec : Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                // As many lines as fit above the drive's card
                Text {
                    id: story
                    readonly property int lines: Math.floor((page.panelSpace - headline.implicitHeight - stateLine.implicitHeight
                                                             - facts.implicitHeight - 3 * details.spacing) / (textSize.lineSpacing * lineHeight))
                    visible: text !== "" && lines > 0
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    lineHeight: 1.15
                    maximumLineCount: Math.max(1, lines)
                    elide: Text.ElideRight
                    text: page.current ? page.texts[page.current.id] || page.current.description : ""
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    FontMetrics {
                        id: textSize
                        font: story.font
                    }
                }
                Column {
                    id: facts
                    width: parent.width
                    spacing: Tokens.spaceS
                    Repeater {
                        model: {
                            const r = page.current
                            if (!r)
                                return []
                            return [[qsTr("Channel"), r.channel],
                                    [qsTr("Recorded"), page.timesText(r)],
                                    [qsTr("Length and size"), [page.lengthText(r), TimerBook.sizeText(r.size)].filter(t => t !== "").join("  ·  ")]]
                                   .filter(f => f[1])
                        }
                        delegate: Column {
                            id: fact
                            required property var modelData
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
                                elide: Text.ElideRight
                                text: fact.modelData[1]
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                        }
                    }
                }
            }
        }

        // ---- The drive ----
        Rectangle {
            id: driveCard
            visible: list.visible
            anchors.left: panel.left
            anchors.right: panel.right
            anchors.top: panel.bottom
            anchors.topMargin: 20
            height: space.implicitHeight + 2 * Tokens.spaceM
            radius: Tokens.radiusL
            color: Tokens.surface
            border.color: Tokens.line
            Column {
                id: space
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 36
                anchors.rightMargin: 36
                spacing: 12
                Item {
                    visible: page.drive.state === "ok"
                    width: parent.width
                    height: 36
                    Item {   // the icon itself never mirrors, its place does
                        id: driveIcon
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 34
                        height: 34
                        SettingsIcon {
                            anchors.fill: parent
                            kind: "drive"
                        }
                    }
                    Text {
                        anchors.left: driveIcon.right
                        anchors.leftMargin: 14
                        anchors.right: free.left
                        anchors.rightMargin: Tokens.spaceS
                        anchors.verticalCenter: parent.verticalCenter
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                        text: page.driveName()
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                    Text {
                        id: free
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: page.freeText()
                        color: page.lowSpace ? Tokens.warn : Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        font.weight: Tokens.weightMedium
                    }
                }
                ProgressLine {
                    visible: page.drive.state === "ok"
                    width: parent.width
                    value: page.drive.total > 0 ? 1 - page.drive.free / page.drive.total : 0
                    fill: page.lowSpace ? Tokens.warn : Tokens.accentHi
                }
                Text {
                    readonly property bool missing: page.box.silent === true || page.drive.state !== "ok"
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    text: missing ? qsTr("Another drive does not answer: its recordings are missing here.")
                        : page.trash ? qsTr("Recently deleted uses %1").arg(TimerBook.sizeText(page.deleted.reduce((sum, r) => sum + r.size, 0))) : page.roomText()
                    color: missing ? Tokens.warn : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                }
                Text {
                    visible: page.box.more === true && !page.trash
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    text: qsTr("Only the newest %1 recordings are shown").arg(page.rows.length)
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                }
            }
        }
    }

    RecordingWindow {
        id: win
        details: !recording ? "" : [recording.channel ? TimerBook.own(recording.channel) : "", page.timesText(recording), TimerBook.sizeText(recording.size)]
                                   .filter(t => t !== "").join("  ·  ")
        story: !recording ? "" : page.texts[recording.id] || recording.description
        progress: recording && recording.until === 0 && page.watched(recording) > 0 ? page.watched(recording) : 0
        progressText: !recording || page.trash ? "" : progress > 0 && progress < 1
            ? qsTr("Watched up to %1 of %2").arg(page.positionText(recording.position)).arg(page.positionText(recording.length)) : page.stateText(recording)
        onPressed: (key) => {
            if (key === "close")
                close()
            else if (key === "ask")
                page.askDelete(recording)
            else if (key === "continue" || key === "start")
                page.play(key === "start")
            else
                page.request(key === "stopDelete" ? "delete" : key, recording, key === "stopDelete")
        }
    }
    TimerToast {
        id: toast
        plain: true
        visible: running && !win.shown
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY + 40
    }

    property alias driveCard: driveCard   // the screen tour checks them
    property alias window: win
    property alias toast: toast

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (win.shown) {
            event.accepted = true
            if (action === "play" || action === "playPause")
                win.waiting || !["continue", "start"].includes(win.buttons[0].key) || play(win.buttons[0].key === "start")
            else if (!event.isAutoRepeat)
                win.handle(action)
            return
        }
        if (trash && ["back", "ok", "red"].includes(action)) {
            event.accepted = true
            if (action === "back" || empty === "noDeleted")
                showTrash(false)
            else if (!current)
                Backend.loadRecordings(true)
            else if (event.isAutoRepeat || pending)
                return
            else if (action === "red")
                askErase(current)
            else
                request("restore", current, false)
            return
        }
        if (action === "blue" && canOpenTrash) {
            showTrash(true)
            event.accepted = true
            return
        }
        if (current && !trash && action === "red") {
            if (!event.isAutoRepeat && !pending) {
                keep()
                askDelete(current)
            }
            event.accepted = true
            return
        }
        if (current && !trash && ["ok", "play", "playPause"].includes(action)) {
            keep()
            win.open(current, playButtons(current))
            if (action !== "ok")
                play(!canContinue(current))   // the window stays only when it cannot be played
            event.accepted = true
            return
        }
        if (action === "ok" && empty !== "" && empty !== "loading") {
            if (empty === "empty")
                openScreen("Guide")
            else
                Backend.loadRecordings(true)
        } else if (action === "yellow" && rows.length > 0 && !trash) {
            keep()   // the same recording stays in focus
            sort = sort === "title" ? "newest" : "title"
            Settings.setValue("recordingsSort", sort)
        }
        if (["ok", "yellow"].includes(action)) {
            event.accepted = true
            return
        }
        const step = { up: -1, down: 1, channelUp: -6, channelDown: 6 }[action]
        if (step === undefined)
            return   // Back goes to Main, which returns to Home or Settings
        list.currentIndex = Math.max(0, Math.min(rows.length - 1, list.currentIndex + step))
        keep()
        event.accepted = true
    }
}
