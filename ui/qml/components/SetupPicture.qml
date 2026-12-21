import QtQuick
import NoNameOS

// Setup wizard step 2, Picture (docs/DECISIONS.md "Wizard: resolution and network steps"). Fixes the
// 720p first start: on entering, the best size is sent to the TV as a 15 s try (the bridge's
// preview, Settings -> Picture & sound uses the same): the TV's own list when it gives one, else
// 1080p, which almost every screen shows. Continue keeps it; with no answer the box goes back by
// itself. OK on another size tries it with "Keep this picture?". Sizes the TV showed nothing for
// are skipped (the bridge remembers them until the box restarts), except the automatic first try:
// with no answer the box goes back (720p on a fresh box), the screen says so ("No answer") and the
// size can be picked again (owner, 24 Nov night). The focus starts on Continue. Without a bridge
// (OpenWebif) the step only explains and Continue moves on.
FocusScope {
    id: step

    signal toContinue()
    // The full-screen item the "Keep this picture?" dialog covers (the wizard page)
    property Item dialogParent: step

    readonly property var av: Backend.avSettings
    readonly property var modes: av.modes || []
    readonly property bool known: av.tvModes === "known"
    readonly property string shownMode: av.preview ? av.preview.mode : (av.mode || "")
    // Best first. SD, interlaced and 30 Hz sizes stay in Settings, for the few who need them.
    readonly property var order: ["2160p", "1080p", "720p"]
    readonly property var choices: order.map(n => modes.find(m => m.mode === n)).filter(m => m !== undefined)
    property bool autoTried: false
    property string trial: ""        // the best size tried on entering, kept by Continue
    property int trialSeconds: 0
    property string noAnswer: ""     // the first try ran out with no answer: shown, not skipped
    // The box has shown the first try at least once: an answer to a question asked before the try
    // started (still without it) must not look like "the try ran out"
    property bool trialSeen: false
    property int current: 0

    function rateFor(m) {
        return m.rates.indexOf("50Hz") >= 0 ? "50Hz" : m.rates[0]
    }
    function best() {
        const usable = choices.filter(m => !m.failed)
        if (usable.length === 0)
            return null
        if (known)
            return usable[0]
        // No list from the screen: 1080p, or the best below it
        return usable.find(m => order.indexOf(m.mode) >= 1) || usable[usable.length - 1]
    }
    function title(mode) {
        const names = { "2160p": qsTr("2160p (4K)"), "1080p": qsTr("1080p (Full HD)"), "720p": "720p", "576p": qsTr("576p (SD)") }
        return names[mode] || mode
    }
    function rateText(rate) {
        return rate === "50Hz" ? "50 Hz" : rate === "60Hz" ? "60 Hz" : rate
    }
    function tryBest() {
        if (autoTried || !visible || choices.length === 0 || av.preview || noAnswer !== "")
            return
        autoTried = true
        const b = best()
        if (!b || b.mode === av.mode)
            return
        if (Backend.previewVideoMode(b.mode, rateFor(b), false)) {
            trial = b.mode
            const box = Backend.avSettings   // a pretend box answers inside the call
            trialSeen = !!(box.preview && box.preview.mode === b.mode)
            trialSeconds = 15
            trialTimer.restart()
            console.info("Setup picture: trying", b.mode, "(" + (known ? "TV's list" : "no list from the screen") + ")")
        }
    }
    // Continue: keep the size on trial
    // The trial is cleared before the box is asked, so its answer never looks like "no answer"
    function keepTrial() {
        const kept = trial
        trial = ""
        trialTimer.stop()
        if (kept !== "" && av.preview) {
            Backend.keepVideoMode()
            console.info("Setup picture: kept", kept)
        }
    }
    function dropTrial() {
        const dropped = trial
        trial = ""
        trialTimer.stop()
        if (dropped !== "" && av.preview)
            Backend.revertVideoMode()
    }
    // Continue first: the picture info may not have arrived yet, and OK there keeps what shows
    function focusFirst() {
        step.toContinue()
    }
    // Up from Continue: the size in use
    function focusLast() {
        current = Math.max(0, choices.findIndex(m => m.mode === shownMode))
        cardColumn.forceActiveFocus()
    }
    function choose(index) {
        const m = choices[index]
        if (!m)
            return
        if (m.mode === shownMode) {
            keepTrial()
            step.toContinue()
            return
        }
        trial = ""
        trialTimer.stop()
        noAnswer = ""
        if (Backend.previewVideoMode(m.mode, rateFor(m)))
            keepDialog.start(title(m.mode) + "  " + rateText(rateFor(m)))
    }

    onVisibleChanged: {
        if (visible) {
            autoTried = false
            Backend.loadAv()
            tryBest()
        } else {
            dropTrial()   // left with Back: the box keeps what it had
        }
    }
    Connections {
        target: Backend
        function onAvChanged() {
            // The first try is gone and nobody kept or undid it: the box went back by itself
            const box = Backend.avSettings   // read directly: the av binding may not have updated yet
            if (step.trial !== "" && box.preview && box.preview.mode === step.trial)
                step.trialSeen = true
            else if (step.trial !== "" && step.trialSeen && !box.preview && box.mode !== undefined) {
                console.info("Setup picture: no answer for", step.trial + ", the box went back to", box.mode)
                step.noAnswer = step.trial
                step.trial = ""
                trialTimer.stop()
            }
            step.tryBest()
        }
    }
    Timer {
        id: trialTimer
        interval: 1000
        repeat: true
        onTriggered: {
            step.trialSeconds -= 1
            if (step.trialSeconds <= 0) {
                stop()
                Backend.loadAv()      // the box has gone back by itself (a newer bridge also says so)
                settleTimer.restart() // ask once more: the box's own 15 s may end just after ours
            }
        }
    }

    Timer {
        id: settleTimer
        interval: 2000
        onTriggered: Backend.loadAv()
    }

    // ---- Sizes, best first ----
    FocusScope {
        id: cardColumn
        anchors.left: parent.left
        anchors.top: parent.top
        width: 900
        height: cards.implicitHeight

        Column {
            id: cards
            width: parent.width
            spacing: Tokens.spaceM

            Repeater {
                model: step.choices
                delegate: Focusable {
                    id: card
                    required property var modelData
                    required property int index
                    readonly property bool inUse: modelData.mode === step.shownMode
                    width: cards.width
                    height: 118
                    radius: Tokens.radiusL
                    focusScale: 1.02
                    focused: cardColumn.activeFocus && step.current === index

                    Rectangle {
                        anchors.fill: parent
                        radius: Tokens.radiusL
                        color: Tokens.surfaceSolid
                        border.color: card.inUse ? Tokens.accentHi : Tokens.line
                        border.width: card.inUse ? 3 : 1
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.right: badge.left
                        anchors.leftMargin: Tokens.spaceL
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Tokens.spaceXS
                        Text {
                            width: parent.width
                            text: "⁦" + step.title(card.modelData.mode) + " · " + step.rateText(step.rateFor(card.modelData)) + "⁩"
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                            font.weight: Tokens.weightMedium
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: card.modelData.failed ? qsTr("Your TV showed nothing with this size")
                                : !card.inUse && step.noAnswer === card.modelData.mode
                                  ? qsTr("No answer, so the box went back. Pick it to try again.")
                                : card.inUse && step.trial === card.modelData.mode
                                  ? qsTr("Best for your TV. Press Continue to keep it; it goes back by itself in %1 s.").arg(step.trialSeconds)
                                : card.inUse ? qsTr("In use")
                                : qsTr("Try it: comes back by itself after 15 seconds")
                            color: card.modelData.failed || (!card.inUse && step.noAnswer === card.modelData.mode)
                                   ? Tokens.warn : Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                    }
                    Rectangle {
                        id: badge
                        visible: card.inUse
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceL
                        anchors.verticalCenter: parent.verticalCenter
                        width: visible ? badgeText.implicitWidth + 2 * Tokens.spaceM : 0
                        height: badgeText.implicitHeight + Tokens.spaceS
                        radius: height / 2
                        color: Tokens.ok
                        Text {
                            id: badgeText
                            anchors.centerIn: parent
                            text: qsTr("In use")
                            color: Tokens.background
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                            font.weight: Tokens.weightMedium
                        }
                    }
                }
            }
        }

        Keys.onPressed: (event) => {
            const action = Remote.action(event.key)
            if (action === "up" && step.current > 0) {
                step.current -= 1
                event.accepted = true
            } else if (action === "down") {
                if (step.current < step.choices.length - 1)
                    step.current += 1
                else
                    step.toContinue()
                event.accepted = true
            } else if (action === "ok") {
                step.choose(step.current)
                event.accepted = true
            }
        }
    }

    // No sizes (no bridge, or not answered yet)
    Text {
        visible: step.choices.length === 0
        anchors.left: parent.left
        anchors.top: parent.top
        width: 900
        text: Backend.connected ? qsTr("Reading what your TV can show…")
                                : qsTr("Picture sizes need the connection to the box. Press Continue; you can choose later in Settings.")
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLabel
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignLeft
    }

    // ---- Help on the far side ----
    Column {
        anchors.right: parent.right
        anchors.top: parent.top
        width: parent.width - cardColumn.width - Tokens.spaceXL
        spacing: Tokens.spaceM

        Rectangle {
            width: parent.width
            height: listHelp.implicitHeight + 2 * Tokens.spaceL
            radius: Tokens.radiusL
            color: Tokens.surface
            Column {
                id: listHelp
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Tokens.spaceL
                spacing: Tokens.spaceS
                Text {
                    width: parent.width
                    text: step.known ? qsTr("Your TV's list") : qsTr("Screen without a list?")
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: Tokens.weightMedium
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                }
                Text {
                    width: parent.width
                    text: step.known ? qsTr("Your TV told the box what it can show, so the best size is chosen for you.")
                                     : qsTr("Some screens and adapters do not say what they can show. Then 1080p is chosen: it works almost everywhere. Higher sizes can be tried for 15 seconds.")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    lineHeight: 1.15
                }
            }
        }
        Rectangle {
            width: parent.width
            height: rescueHelp.implicitHeight + 2 * Tokens.spaceL
            radius: Tokens.radiusL
            color: Tokens.surface
            border.color: Tokens.warn
            border.width: 2
            Column {
                id: rescueHelp
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Tokens.spaceL
                spacing: Tokens.spaceS
                Text {
                    width: parent.width
                    text: qsTr("Black screen later?")
                    color: Tokens.warn
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: Tokens.weightMedium
                    horizontalAlignment: Text.AlignLeft
                }
                Text {
                    width: parent.width
                    text: qsTr("Press 0 five times quickly. The box switches to 720p, which every TV shows.")
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    lineHeight: 1.15
                }
            }
        }
    }

    VideoModeKeep {
        id: keepDialog
        parent: step.dialogParent
        anchors.fill: parent
    }
}
