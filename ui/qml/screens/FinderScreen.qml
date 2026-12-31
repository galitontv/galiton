import QtQuick
import NoNameOS

// Settings > Channels & tuner > Signal finder: big numbers while the dish is being turned (docs/mockups/
// signal-finder*.png, DECISIONS "Plan for our own dish, signal finder and scan screens"). It uses the setup that is
// saved; motors and special setups stay in Enigma2's own finder ("Advanced"). The box reads the signal twice a second
// (Backend.dishState.signal); this page keeps the last 60 seconds and the best value. Leaving the page stops it and
// the channel from before comes back.
FocusScope {
    id: page
    focus: true
    signal openScreen(string name)

    // ---- What can be looked at ----
    readonly property var usable: DishBook.tuners.filter(t => DishBook.places(t).length > 0)
    readonly property var tuner: DishBook.tuner(slot)
    readonly property bool aerial: tuner !== null && tuner.kind === "aerial"
    readonly property var sats: DishBook.places(tuner)
    property int slot: -1
    property int pos: 0                 // 0: an aerial
    readonly property var sat: aerial ? null : sats.find(s => s.pos === pos) || null
    property var list: []               // the transponders of this satellite or aerial region
    property int tp: 0
    readonly property var transponder: list[tp] || null

    // ---- What the box measures ----
    property bool waiting: true         // the numbers still belong to the choice from before
    property bool asking: false         // asked for, the box has not answered yet
    property string notice: ""          // why it does not run
    readonly property bool running: DishBook.job === "finder" && !waiting
    readonly property var signalNow: running ? DishBook.state.signal || null : null
    readonly property bool locked: signalNow !== null && signalNow.locked === true
    readonly property int quality: locked ? signalNow.quality : 0
    readonly property bool weak: locked && DishBook.weak({ state: "found", quality: quality, snr: signalNow.snr }, aerial)
    property bool answered: false       // the tuner still tries: too early to say "No signal"
    property var samples: []            // one a second, 60 of them
    property int half: -1               // the first of two readings of a second
    property int best: 0
    function restart() {
        samples = []
        half = -1
        best = 0
    }
    onSignalNowChanged: {
        if (signalNow === null)
            return
        if (signalNow.locked || signalNow.state !== "TUNING" || samples.length >= 6)
            answered = true
        const now = signalNow.locked ? signalNow.quality : 0
        best = Math.max(best, now)
        if (half < 0) {
            half = now
        } else {
            samples = samples.concat([Math.max(half, now)]).slice(-60)
            half = -1
        }
    }

    // ---- Choosing and starting ----
    property string asked: ""           // which list the box was asked for
    readonly property string wanted: slot + "|" + pos
    function choose(newSlot, newPos) {
        slot = newSlot
        pos = newPos
        waiting = true
        notice = ""
        list = []
        restart()
        askList()
    }
    function askList() {
        if (asked !== "")
            return   // the answer comes first; then the list that is wanted now
        asked = wanted
        if (!Backend.dishRequest("transponders", aerial ? { slot: slot } : { slot: slot, pos: pos })) {
            asked = ""
            notice = DishBook.why("no answer", "")
        }
    }
    function begin() {
        if (!transponder)
            return
        waiting = true
        answered = false
        notice = ""
        restart()
        const fields = { slot: slot, index: tp }
        if (!aerial)
            fields.pos = pos
        asking = Backend.dishRequest("finder", fields)
        if (!asking)
            notice = DishBook.why("no answer", "")
    }
    Timer {
        id: soon   // Left/Right held down: the box follows when the key rests
        interval: 450
        onTriggered: page.begin()
    }
    function change(step) {
        instead = false
        const next = (i, n) => (i + step + n) % n
        if (card.key === "sat" && sats.length > 1) {
            choose(slot, sats[next(sats.findIndex(s => s.pos === pos), sats.length)].pos)
        } else if (card.key === "tp" && list.length > 1) {
            tp = next(tp, list.length)
            waiting = true
            soon.restart()
        } else if (card.key === "tuner" && usable.length > 1) {
            const t = usable[next(usable.findIndex(u => u.slot === slot), usable.length)]
            const same = DishBook.places(t).find(s => s.pos === pos)   // the same satellite on the other tuner
            choose(t.slot, same ? pos : DishBook.places(t)[0].pos)
        }
    }
    property var from: null             // the frequency a search found nothing on, see Session.finderAt
    property bool instead: false        // it is not in the box's list: another one is shown, and the page says so
    // Its place in the list, as near as the search takes it; else the box's own proposal
    function start(best) {
        if (from === null)
            return best
        const found = list.findIndex(t => aerial ? Math.abs(t.mhz - from.mhz) <= 1
            : Math.abs(t.mhz - from.mhz) <= 2 && t.pol === from.pol && Math.abs(t.rate - from.rate) <= 5 && t.system === from.system)
        from = null
        instead = found < 0
        return found >= 0 ? found : best
    }
    function first() {
        if (from !== null && DishBook.places(DishBook.tuner(from.slot)).some(s => s.pos === from.pos))
            choose(from.slot, from.pos)
        else if (slot >= 0 && sats.length > 0)
            choose(slot, sats.some(s => s.pos === pos) ? pos : sats[0].pos)
        else if (usable.length > 0)
            choose(usable[0].slot, DishBook.places(usable[0])[0].pos)
    }

    Component.onCompleted: {
        from = Session.finderAt
        Session.finderAt = null
        first()
        if (slot < 0)
            Backend.loadDish()
    }
    Component.onDestruction: {
        if (asking || DishBook.job === "finder")
            Backend.dishRequest("stop", {})
    }
    Connections {
        target: Backend
        function onDishChanged() {
            if (page.slot < 0 || page.sats.length === 0)
                page.first()
        }
        function onHandoverChanged() {
            if (Backend.handoverScreen === "") {   // back from Enigma2's own finder
                Backend.loadDish()
                page.first()
            }
        }
        function onHandoverFailed(screen, error) {
            if (screen === "satfinder")
                page.notice = error === "no tuner set up" ? qsTr("Set up a tuner first.") : DishBook.why("busy", "")
        }
        function onDishStateChanged() {
            const last = Backend.dishState.last
            if (!page.waiting && !Backend.dishState.job && last && last.job === "finder")
                page.notice = DishBook.why(last.why, "finder")
        }
        function onDishDone(what, ok, answer) {
            if (what === "transponders") {
                const old = page.asked !== page.wanted
                page.asked = ""
                if (old) {
                    page.askList()
                } else if (ok && answer.transponders.length > 0) {
                    page.list = Array.from(answer.transponders)
                    page.tp = page.start(answer.best || 0)
                    page.begin()
                } else {
                    page.notice = ok ? qsTr("The box has no list for this satellite.") : DishBook.why(answer.error, "finder")
                }
            } else if (what === "finder") {
                page.asking = false
                if (ok)
                    page.waiting = soon.running
                else
                    page.notice = DishBook.why(answer.error, "finder")
            }
        }
    }

    // ---- Words ----
    readonly property bool nothing: usable.length === 0
    readonly property color stateTone: locked && DishBook.state.signal.sat !== "other" ? Tokens.ok : (signalNow === null || !answered) && notice === "" && !nothing ? Tokens.textSecondary : Tokens.warn
    readonly property string stateWord: nothing ? qsTr("No tuner to use") : notice !== "" ? qsTr("Stopped") : signalNow === null || !answered ? qsTr("Starting…")
        : !locked ? qsTr("No signal") : signalNow.sat === "other" ? qsTr("Other satellite") : qsTr("Locked")
    readonly property string stateText: {
        if (nothing)
            return DishBook.tuners.length > 0 ? qsTr("Set up your dish first, or open Advanced.") : ""
        if (notice !== "")
            return notice
        if (instead)
            return qsTr("The numbers you searched are not in the box's list. This is another transponder or frequency.")
        if (signalNow === null || !answered)
            return ""
        if (!locked)
            return aerial ? qsTr("Try another frequency (Left / Right), or turn the aerial.") : qsTr("Turn the dish very slowly, then wait a few seconds.")
        if (aerial)
            return qsTr("Now fine-tune.")
        switch (signalNow.sat) {
        case "found": return qsTr("Expected satellite found. Now fine-tune.")
        case "other": return qsTr("This is %1. Turn on to %2.").arg(DishBook.sat(signalNow.other)).arg(DishBook.sat(sat))
        case "unknown": return qsTr("The satellite does not say its name.")
        }
        return qsTr("Reading which satellite this is…")
    }
    readonly property string bestText: best <= 0 ? "" : signalNow === null || quality >= best - 3 ? qsTr("Best so far: %1").arg(DishBook.percent(best))
        : (locked ? qsTr("Best so far: %1 · turn back a little") : qsTr("Best so far: %1 · turn back slowly")).arg(DishBook.percent(best))

    // ---- The cards on the left ----
    readonly property var cards: {
        const all = []
        if (!nothing) {
            const t = transponder
            if (!aerial)
                all.push({ key: "sat", title: qsTr("Satellite"), value: DishBook.sat(sat), more: "", arrows: sats.length > 1 })
            all.push({ key: "tp", title: aerial ? qsTr("Frequency") : qsTr("Transponder"),
                       value: !t ? "…" : TimerBook.ltr(aerial ? t.mhz + " MHz" : t.mhz + " " + t.pol + " · " + t.rate),
                       more: !t ? "" : TimerBook.ltr(t.system + " · " + (tp + 1) + " / " + list.length), arrows: list.length > 1 })
            all.push({ key: "tuner", title: qsTr("Tuner"), value: tuner ? DishBook.name(tuner) : "", more: "", arrows: usable.length > 1 })
        }
        all.push({ key: "advanced", title: qsTr("Advanced"), value: "", more: qsTr("Enigma2's signal finder, for motors and special setups"), arrows: false })
        return all
    }
    property string current: "sat"
    readonly property int at: Math.max(0, cards.findIndex(c => c.key === current))
    readonly property var card: cards[at]

    component Bar: Rectangle {
        property real part: 0
        property color tone: Tokens.ok
        height: 18
        radius: height / 2
        color: Tokens.withAlpha(Tokens.track, 0.12)
        Rectangle {
            anchors.left: parent.left
            width: Math.max(parent.part > 0 ? parent.height : 0, parent.width * Math.min(1, parent.part))
            height: parent.height
            radius: parent.radius
            color: parent.tone
        }
    }
    component Words: Text {
        color: Tokens.textSecondary
        horizontalAlignment: Text.AlignLeft
        textFormat: Text.PlainText
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
    }

    ScreenFrame {
        anchors.fill: parent
        background: "solid"   // live TV is stopped here
        showLogo: false
        crumb: DishBook.crumb
        title: qsTr("Signal finder")
        hints: {
            const list = []
            if (page.card.key === "advanced")
                list.push(["OK", qsTr("Open")])
            else if (page.notice !== "")
                list.push(["OK", qsTr("Try again")])
            else
                list.push(["OK", qsTr("Reset best")])
            if (page.card.arrows)
                list.unshift([qsTr("Left / Right"), qsTr("Change")])
            list.push([qsTr("Back"), qsTr("Return to your channel")])
            return list
        }

        Item {
            id: side
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 500
            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: Tokens.spaceS + 4
                Repeater {
                    model: page.cards.length - 1   // a number: the cards stay while values change
                    delegate: Focusable {
                        id: one
                        required property int index
                        readonly property var c: page.cards[index] || page.card
                        readonly property bool turns: focused && c.arrows === true
                        width: side.width
                        height: words.implicitHeight + 2 * 22
                        radius: Tokens.radiusM
                        focusScale: 1.01
                        focused: page.activeFocus && index === page.at
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: one.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.surface2, 0.5)
                        }
                        Column {
                            id: words
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.margins: Tokens.spaceL
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Words {
                                width: parent.width
                                text: one.c.title
                            }
                            Item {
                                width: parent.width
                                height: value.implicitHeight
                                Words {
                                    visible: one.turns
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Language.rtl ? "›" : "‹"
                                    color: Tokens.accentHi
                                    font.pixelSize: Tokens.textSubtitle
                                }
                                Words {
                                    id: value
                                    anchors.left: parent.left
                                    anchors.leftMargin: one.turns ? 40 : 0
                                    anchors.right: parent.right
                                    anchors.rightMargin: one.turns ? 40 : 0
                                    text: one.c.value
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                    color: Tokens.textPrimary
                                    font.pixelSize: Tokens.textSubtitle
                                    font.weight: Tokens.weightMedium
                                }
                                Words {
                                    visible: one.turns
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Language.rtl ? "‹" : "›"
                                    color: Tokens.accentHi
                                    font.pixelSize: Tokens.textSubtitle
                                }
                            }
                            Words {
                                visible: one.c.more !== ""
                                width: parent.width
                                text: one.c.more
                                font.pixelSize: Tokens.textSmall
                            }
                        }
                    }
                }
            }
            Focusable {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: advanced.implicitHeight + 2 * Tokens.spaceM
                radius: Tokens.radiusM
                focusScale: 1.01
                focused: page.activeFocus && page.card.key === "advanced"
                Rectangle {
                    anchors.fill: parent
                    radius: Tokens.radiusM
                    color: parent.focused ? Tokens.surface2 : "transparent"
                    border.color: Tokens.line
                }
                Column {
                    id: advanced
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: Tokens.spaceL
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    Words {
                        width: parent.width
                        text: page.cards[page.cards.length - 1].title
                        color: Tokens.textPrimary
                        font.pixelSize: Tokens.textLabel
                        font.weight: Tokens.weightMedium
                    }
                    Words {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: page.cards[page.cards.length - 1].more
                        font.pixelSize: Tokens.textSmall
                    }
                }
            }
        }

        // Found or not, in one word and one line
        Rectangle {
            id: banner
            anchors.left: side.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: parent.right
            anchors.top: parent.top
            height: Math.max(104, said.implicitHeight + 2 * Tokens.spaceS)
            radius: Tokens.radiusM
            color: Tokens.withAlpha(page.stateTone, 0.14)
            border.color: page.stateTone
            border.width: 2
            Words {
                id: word
                anchors.left: parent.left
                anchors.leftMargin: Tokens.spaceL
                anchors.verticalCenter: parent.verticalCenter
                text: page.stateWord
                color: Tokens.textPrimary
                font.pixelSize: Tokens.textSubtitle + 6
                font.weight: Tokens.weightSemibold
            }
            Words {
                id: said
                anchors.left: word.right
                anchors.leftMargin: Tokens.spaceM
                anchors.right: parent.right
                anchors.rightMargin: Tokens.spaceL
                anchors.verticalCenter: parent.verticalCenter
                wrapMode: Text.WordWrap
                text: page.stateText
                color: Tokens.textPrimary
                font.pixelSize: Tokens.textLabel
            }
        }

        Rectangle {
            id: qualityCard
            anchors.left: banner.left
            anchors.right: strengthCard.left
            anchors.rightMargin: Tokens.spaceM
            anchors.top: banner.bottom
            anchors.topMargin: Tokens.spaceM
            height: 330
            radius: Tokens.radiusL
            color: Tokens.surfaceSolid
            Words {
                id: qualityTitle
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.margins: Tokens.spaceL
                text: qsTr("Quality")
                font.pixelSize: Tokens.textLabel
            }
            Item {   // readable from the roof hatch: the number stays left-to-right, on the reading side
                anchors.left: parent.left
                anchors.leftMargin: Tokens.spaceL
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: 8
                width: big.width + 20 + sign.width
                height: big.height
                Item {
                    anchors.fill: parent
                    LayoutMirroring.enabled: false
                    LayoutMirroring.childrenInherit: true
                    Words {
                        id: big
                        text: page.quality
                        color: Tokens.textPrimary
                        font.pixelSize: Tokens.textDisplay * 2
                        font.weight: Tokens.weightBold
                    }
                    Words {
                        id: sign
                        anchors.left: big.right
                        anchors.leftMargin: 20
                        anchors.baseline: big.baseline
                        text: "%"
                        font.pixelSize: Tokens.textDisplay
                        font.weight: Tokens.weightMedium
                    }
                }
            }
            Bar {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: Tokens.spaceL
                part: page.quality / 100
                tone: page.weak || page.stateTone === Tokens.warn ? Tokens.warn : Tokens.ok
            }
        }
        Rectangle {
            id: strengthCard
            anchors.right: parent.right
            anchors.top: qualityCard.top
            width: 484
            height: qualityCard.height
            radius: Tokens.radiusL
            color: Tokens.surfaceSolid
            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Tokens.spaceL
                spacing: 4
                Words {
                    width: parent.width
                    text: qsTr("Signal strength")
                    font.pixelSize: Tokens.textLabel
                }
                Words {
                    width: parent.width
                    text: page.signalNow ? DishBook.percent(page.signalNow.strength) : "–"
                    color: Tokens.textPrimary
                    font.pixelSize: Tokens.textHeading
                    font.weight: Tokens.weightSemibold
                }
                Bar {
                    width: parent.width
                    height: 12
                    part: page.signalNow ? page.signalNow.strength / 100 : 0
                    tone: Tokens.accentHi
                }
                Item {
                    width: 1
                    height: Tokens.spaceS
                }
                Repeater {
                    model: [qsTr("SNR"), qsTr("Errors (BER)")]
                    delegate: Item {
                        id: number
                        required property int index
                        required property string modelData
                        readonly property var v: !page.locked ? null : index === 0 ? page.signalNow.snr : page.signalNow.errors
                        width: parent.width
                        height: 52
                        Words {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: number.modelData
                            font.pixelSize: Tokens.textLabel
                        }
                        Words {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: typeof number.v !== "number" ? "–" : TimerBook.ltr(number.index === 0 ? number.v.toFixed(1) + " dB" : String(number.v))
                            color: Tokens.textPrimary
                            font.pixelSize: Tokens.textLabel
                            font.weight: Tokens.weightMedium
                        }
                    }
                }
            }
        }

        Rectangle {
            anchors.left: banner.left
            anchors.right: parent.right
            anchors.top: qualityCard.bottom
            anchors.topMargin: Tokens.spaceM
            anchors.bottom: parent.bottom
            radius: Tokens.radiusL
            color: Tokens.surfaceSolid
            Words {
                id: chartTitle
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.margins: Tokens.spaceL
                anchors.topMargin: Tokens.spaceM
                text: qsTr("Quality, last 60 seconds")
            }
            Words {
                anchors.right: parent.right
                anchors.rightMargin: Tokens.spaceL
                anchors.verticalCenter: chartTitle.verticalCenter
                text: page.bestText
                color: Tokens.warn
                font.weight: Tokens.weightSemibold
            }
            Item {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: chartTitle.bottom
                anchors.bottom: parent.bottom
                anchors.margins: Tokens.spaceL
                anchors.topMargin: Tokens.spaceS
                LineChart {
                    id: chart
                    anchors.fill: parent
                    lineWidth: 4
                    series: [{ values: page.samples, color: Tokens.ok, fill: true }]
                }
                Row {   // the best value, as a dashed line at its height in the chart
                    visible: page.best > 0
                    y: Math.round(parent.height - 3 - page.best / 100 * (parent.height - 6)) - 1
                    spacing: 12
                    Repeater {
                        model: Math.floor(chart.width / 28)
                        delegate: Rectangle {
                            width: 16
                            height: 3
                            color: Tokens.warn
                        }
                    }
                }
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "up" || action === "down") {
            const next = (at + (action === "up" ? -1 : 1) + cards.length) % cards.length
            current = cards[next].key
        } else if (action === "left" || action === "right") {
            change((action === "right") !== Language.rtl ? 1 : -1)
        } else if (action === "ok") {
            if (card.key === "advanced")
                Backend.handover("satfinder")
            else if (notice !== "")
                transponder ? begin() : first()
            else
                restart()
        } else {
            return   // Back goes to Main, which returns to Settings
        }
        event.accepted = true
    }
}
