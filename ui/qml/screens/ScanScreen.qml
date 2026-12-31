import QtQuick
import NoNameOS

// Settings > Channels & tuner > Automatic scan and Manual scan (DECISIONS "Plan for our own dish, signal finder and
// scan screens"): what the dish and the aerial can receive, one press to search it, progress, and a plain result.
// Enigma2 searches (bridge dishscan.py). Nothing is ever deleted here; "delete old channels first", cable and the
// other special choices stay in Enigma2's own screen, one row further down. Leaving the page stops the search.
FocusScope {
    id: page
    focus: true
    signal openScreen(string name)
    signal closeScreen()

    // "auto": the places to search; "manual": one frequency, typed
    property string view: "auto"
    property int at: 0
    property bool onCard: true
    property string notice: ""       // why it did not start

    // ---- What can be searched ----
    property bool asked: false       // the box has answered
    property var places: []
    property var had: null           // channels on the box before: { tv, radio }
    property var without: ({})          // places the viewer leaves out
    readonly property var wanted: places.filter(p => !without[p.id])
    function placeName(p) { return p.kind === "aerial" ? qsTr("Aerial") : DishBook.sat(p) }
    function placeText(p) {
        return (p.kind === "aerial" ? DishBook.region(p.region) : TimerBook.own(p.name)) + "  ·  " + qsTr("Tuner %1").arg(TimerBook.ltr(p.letter))
    }
    function ask() { Backend.dishRequest("scanPlaces", {}) }

    // ---- The search ----
    property bool mine: false        // the state belongs to a search seen on this page
    property bool started: false     // asked for, not running yet
    readonly property bool running: DishBook.job === "scan"
    readonly property var scan: mine ? DishBook.state.scan || null : null
    readonly property var done: !running && scan ? scan.done || null : null
    readonly property var last: DishBook.state.last || null
    readonly property string ended: done && last && last.job === "scan" ? last.why : ""
    readonly property int fresh: done ? done.newTv + done.newRadio : 0
    onRunningChanged: {
        if (running) {
            mine = true
            started = false
            at = 0
            onCard = true
        }
    }
    function search() {
        notice = ""
        const fields = view === "auto" ? { places: wanted.map(p => p.id) } : { places: [place.id], manual: { mhz: mhz } }
        if (view === "manual" && !aerial)
            Object.assign(fields.manual, { pol: pol, rate: rate, system: system })
        started = true
        if (!Backend.dishRequest("scan", fields)) {
            started = false
            notice = DishBook.why("no answer", "")
        }
    }
    function again() {
        mine = false
        notice = ""
        at = 0
        onCard = true
        ask()
    }

    // ---- One frequency ----
    property string placeId: ""
    readonly property var place: places.find(p => p.id === placeId) || places[0] || null
    readonly property bool aerial: place !== null && place.kind === "aerial"
    property int mhz: 0
    property int rate: 0
    property string pol: "H"
    property string system: "DVB-S2"
    property bool typing: false      // the next digit goes on with the number
    property string listOf: ""       // whose transponders were asked for
    readonly property var polNames: ({ H: qsTr("Horizontal"), V: qsTr("Vertical"), L: qsTr("Left"), R: qsTr("Right") })
    function begin() {               // starts with a strong transponder of the place: something that works
        if (!place || listOf !== "")
            return
        listOf = place.id
        if (!Backend.dishRequest("transponders", aerial ? { slot: place.slot } : { slot: place.slot, pos: place.pos }))
            listOf = ""
    }
    function openManual() {
        view = "manual"
        notice = ""
        at = 1
        onCard = false
        begin()
    }
    function digit(d) {
        const key = current.key, longest = aerial ? 3 : 5
        const now = typing ? page[key] : 0
        page[key] = String(now).length >= longest ? d : now * 10 + d
        typing = true
        notice = ""
    }
    onAtChanged: typing = false

    // ---- Rows ----
    readonly property var rows: {
        const list = []
        if (view === "manual" && !scan) {
            if (!place)
                return list
            list.push({ key: "place", icon: aerial ? "wifi" : "dish", name: aerial ? qsTr("Aerial") : qsTr("Satellite"), text: aerial ? DishBook.region(place.region) : DishBook.sat(place),
                        label: places.length > 1 ? qsTr("Change") : "" },
                      { key: "mhz", mark: "F", name: qsTr("Frequency"), text: mhz ? TimerBook.ltr(mhz + " MHz") : "…", label: TimerBook.ltr("0–9") })
            if (!aerial)
                list.push({ key: "pol", mark: pol, name: qsTr("Polarisation"), text: polNames[pol], label: qsTr("Change") },
                          { key: "rate", mark: "S", name: qsTr("Symbol rate"), text: rate ? TimerBook.ltr(String(rate)) : "…", label: TimerBook.ltr("0–9") },
                          { key: "system", mark: system === "DVB-S2" ? "2" : "1", name: qsTr("System"), text: TimerBook.ltr(system), label: qsTr("Change") })
            return list
        }
        for (const p of places) {
            const s = scan ? Array.from(scan.places).find(x => x.id === p.id) : null
            if (scan && !s)
                continue
            const row = { key: "place", place: p, icon: p.kind === "aerial" ? "wifi" : "dish", name: placeName(p), text: placeText(p), label: "", tone: Tokens.textSecondary }
            if (!s) {
                row.label = without[p.id] ? qsTr("Left out") : qsTr("Search")
                row.tone = without[p.id] ? Tokens.textSecondary : Tokens.ok
            } else if (s.state === "running") {
                row.label = running ? DishBook.percent(s.percent) : ""
                row.tone = Tokens.accentHi
            } else if (s.state === "waiting") {
                row.label = running ? qsTr("Waiting") : qsTr("Not searched")
            } else if (s.state === "done") {
                row.label = s.found > 0 ? channels(s.found) : qsTr("No channels")
                row.tone = s.found > 0 ? Tokens.ok : Tokens.warn
            } else {
                row.label = ended === "done" ? qsTr("Failed") : qsTr("Stopped")
                row.tone = Tokens.warn
            }
            list.push(row)
        }
        if (!scan) {
            if (places.length > 0)
                list.push({ key: "one", icon: "search", name: qsTr("Search one frequency only"), text: qsTr("When you know the numbers of a channel that is missing") })
            else if (asked && !theirs)
                list.push({ key: "setup", icon: "dish", name: qsTr("Dish & tuners"), text: qsTr("Set up your dish or aerial first") })
            list.push({ key: "else", icon: "external", name: qsTr("Something else"), text: qsTr("Cable TV, or delete old channels first: Enigma2's own screen") })
        }
        return list
    }
    readonly property var current: rows[Math.max(0, Math.min(at, rows.length - 1))] || ({ key: "" })
    function channels(n) { return qsTr("%n channel(s)", "", n) }
    function count(n) { return TimerBook.ltr(Number(n).toLocaleString(Qt.locale(Language.code === "fr" ? "fr_FR" : "en_US"), "f", 0)) }

    // Set up, but not for our pages: a motor, cable TV, several kinds in one tuner
    readonly property bool theirs: DishBook.tuners.some(t => !["new", "nothing"].includes(t.how))
    // Our finder knows the tuner that was searched; with a one-cable system only Enigma2's does
    readonly property bool ourFinder: view === "manual" && place ? DishBook.places(DishBook.tuner(place.slot)).length > 0
        : DishBook.tuners.some(t => DishBook.places(t).length > 0)

    // ---- The card ----
    readonly property string cardTitle: running ? qsTr("Searching…") : done ? (fresh > 0 ? qsTr("%n new channel(s)", "", fresh) : ended === "done" ? (scan.found > 0 ? qsTr("No new channels") : qsTr("No channels found")) : qsTr("The search was stopped"))
        : view === "manual" ? qsTr("Search one frequency") : qsTr("Search for channels")
    readonly property string cardText: {
        if (running)
            return qsTr("Live TV comes back when the search ends. Your channels and favourites stay as they are.")
        if (done) {
            const why = ended === "done" || ended === "stop" ? "" : DishBook.why(ended, "scan") + "\n\n"
            if (scan.found === 0 && ended === "done")
                return ourFinder ? qsTr("Is there a signal? The signal finder shows it.") : qsTr("Is there a signal? Enigma2's own signal finder shows it.")
            if (scan.found === 0)
                return why + qsTr("Nothing was changed.")
            return why + qsTr("Everything this search found is in the list \"Last Scanned\". Your own lists and favourites are as before.")
        }
        if (view === "manual")
            return aerial ? qsTr("Type the frequency with the number keys. The numbers are often on the website of your TV network.")
                          : qsTr("Type the numbers with the number keys, and change the rest with OK. A wrong number may bring channels you did not expect, but never takes one away.")
        if (places.length === 0)
            return !asked ? "" : theirs ? qsTr("Your tuners can only be searched in Enigma2's own screen: press OK on \"Something else\".")
                : qsTr("No tuner is set up yet, so there is nothing to search.")
        return qsTr("Live TV stops during the search and comes back afterwards. It can take 10 minutes or more for each satellite or aerial.") + "\n\n"
            + qsTr("New channels are added and names are brought up to date. Nothing is deleted, and your favourites stay. A channel that moved to another frequency comes in as a new one.")
    }
    readonly property var facts: {
        if (running)
            return scan && scan.names.length > 0 ? [[qsTr("Found so far"), channels(scan.found)], [qsTr("Last ones"), Array.from(scan.names).slice(0, 3).map(n => TimerBook.own(n)).join("\n")]] : []
        if (done)
            return [[qsTr("New TV channels"), count(done.newTv)], [qsTr("New radio stations"), count(done.newRadio)], [qsTr("On the box now"), qsTr("%1 TV · %2 radio").arg(count(done.tv)).arg(count(done.radio))]]
        return view === "auto" && had ? [[qsTr("On the box now"), qsTr("%1 TV · %2 radio").arg(count(had.tv)).arg(count(had.radio))]] : []
    }
    readonly property var buttons: {
        if (running)
            return [{ key: "stop", label: qsTr("Stop") }]
        if (started)
            return []
        if (done)
            return (scan.found === 0 && ended === "done" ? [{ key: "finder", label: qsTr("Signal finder") }] : []).concat([{ key: "close", label: qsTr("Done") }, { key: "again", label: qsTr("Search again") }])
        if (view === "manual")
            return place && mhz > 0 && (aerial || rate > 0) ? [{ key: "search", label: qsTr("Search") }] : []
        return wanted.length > 0 ? [{ key: "search", label: qsTr("Search now") }] : []
    }
    onButtonsChanged: {
        if (!buttons.some(b => b.key === actions.current))
            actions.current = buttons.length ? buttons[0].key : ""
    }

    Component.onCompleted: {
        if (running)
            mine = true
        if (!DishBook.loaded)
            Backend.loadDish()
        ask()
    }
    Component.onDestruction: {
        if (started || DishBook.job === "scan")
            Backend.dishRequest("stop", {})
    }
    Connections {
        target: Backend
        function onHandoverChanged() {
            if (Backend.handoverScreen === "") {   // back from Enigma2's own screen
                Backend.loadDish()
                page.again()
            }
        }
        function onHandoverFailed(screen, error) {
            if (["scan", "manualscan", "satfinder"].includes(screen))
                win.tell(qsTr("Enigma2's screen did not open"), error === "no tuner set up" ? qsTr("Set up a tuner first.") : qsTr("Try again in a moment."))
        }
        function onDishDone(what, ok, answer) {
            if (what === "scanPlaces") {
                page.asked = true
                if (!ok) {
                    page.notice = DishBook.why(answer.error, "")
                    return
                }
                page.places = Array.from(answer.places)
                page.had = { tv: answer.tv, radio: answer.radio }
                if (!page.running && !page.scan && page.places.length === 0)
                    page.onCard = false
                if (Session.scanManual && page.places.length > 0)
                    page.openManual()
                Session.scanManual = false
            } else if (what === "scan" && !ok) {
                page.started = false
                page.notice = answer.error === "frequency" ? qsTr("This frequency is not possible. It lies within %1.").arg(TimerBook.ltr(page.aerial ? "47–870 MHz" : "10700–12750 MHz"))
                    : answer.error === "rate" ? qsTr("This symbol rate is not possible. It lies within %1.").arg(TimerBook.ltr("1000–60000"))
                    : answer.error === "satellite" ? qsTr("The setup of your tuners has changed. Open this page again.") : DishBook.why(answer.error, "scan")
            } else if (what === "transponders") {
                const old = !page.place || page.listOf !== page.place.id
                page.listOf = ""
                if (old) {
                    page.begin()
                } else if (ok && answer.transponders.length > 0) {
                    const t = answer.transponders[answer.best || 0]
                    page.mhz = Math.round(t.mhz)
                    if (!page.aerial) {
                        page.pol = t.pol
                        page.rate = t.rate
                        page.system = t.system === "DVB-S" ? "DVB-S" : "DVB-S2"
                    }
                }
            }
        }
    }

    ScreenFrame {
        anchors.fill: parent
        background: "dimmed"
        showLogo: false
        crumb: DishBook.crumb
        title: page.view === "manual" ? qsTr("Manual scan") : qsTr("Automatic scan")
        hints: {
            if (win.mode === "list")
                return [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Return")]]
            const list = [], key = page.current.key
            if (page.onCard && page.buttons.length > 0 || !page.scan && ["one", "setup", "else"].includes(key))
                list.push(["OK", qsTr("Choose")])
            else if (page.view === "auto" && !page.scan && key === "place")
                list.push(["OK", page.without[page.current.place.id] ? qsTr("Search too") : qsTr("Leave out")])
            else if (page.view === "manual" && !page.scan)
                list.push(key === "mhz" || key === "rate" ? [TimerBook.ltr("0–9"), qsTr("Type")] : ["OK", qsTr("Change")])
            list.push([qsTr("Back"), page.running ? qsTr("Stop") : qsTr("Return")])
            return list
        }

        Item {
            id: side
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1096
            ListView {
                id: list
                anchors.fill: parent
                anchors.margins: -14   // room for the focus ring, which a scrolling list would cut off
                anchors.bottomMargin: 0
                clip: count * 120 > side.height
                spacing: 16
                topMargin: 14
                bottomMargin: 14
                interactive: false
                highlightMoveDuration: Tokens.motionFast
                model: page.rows.length   // a number: the rows keep their place while the box answers
                currentIndex: page.at
                highlightRangeMode: ListView.ApplyRange
                preferredHighlightBegin: 120
                preferredHighlightEnd: height - 120
                delegate: Item {
                    id: one
                    required property int index
                    readonly property var r: page.rows[index] || page.current
                    width: list.width
                    height: 104
                    z: row.focused ? 1 : 0
                    DishRow {
                        id: row
                        x: 14
                        width: side.width - Tokens.spaceS
                        focused: page.activeFocus && !page.onCard && one.index === page.at
                        mark: one.r.mark || ""
                        icon: one.r.icon || ""
                        name: one.r.name || ""
                        text: one.r.text || ""
                        label: one.r.label || ""
                        tone: one.r.tone || Tokens.textSecondary
                    }
                }
            }
        }

        Rectangle {
            anchors.left: side.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: parent.right
            anchors.top: parent.top
            height: card.implicitHeight + 2 * 40
            radius: Tokens.radiusL
            color: Tokens.surface
            border.color: Tokens.line
            Column {
                id: card
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 40
                spacing: Tokens.spaceM
                Words {
                    text: page.cardTitle
                    wrapMode: Text.Wrap
                    color: page.done && page.fresh > 0 ? Tokens.ok : Tokens.textPrimary
                    font.pixelSize: Tokens.textSubtitle + 4
                    font.weight: Tokens.weightSemibold
                }
                Words {
                    visible: page.running
                    text: DishBook.percent(page.scan ? page.scan.percent : 0)
                    color: Tokens.textPrimary
                    font.pixelSize: Tokens.textHeading
                    font.weight: Tokens.weightSemibold
                }
                Rectangle {
                    visible: page.running
                    width: parent.width
                    height: 14
                    radius: 7
                    color: Tokens.withAlpha(Tokens.track, 0.12)
                    Rectangle {
                        anchors.left: parent.left
                        width: page.scan && page.scan.percent > 0 ? Math.max(parent.height, parent.width * page.scan.percent / 100) : 0
                        height: parent.height
                        radius: 7
                        color: Tokens.accentHi
                    }
                }
                Words {
                    visible: page.notice !== ""
                    text: page.notice
                    wrapMode: Text.WordWrap
                    color: Tokens.warn
                }
                Words {
                    visible: text !== ""
                    text: page.cardText
                    wrapMode: Text.WordWrap
                    lineHeight: 1.2
                }
                Repeater {
                    model: page.facts
                    delegate: Column {
                        id: fact
                        required property var modelData
                        width: card.width
                        spacing: Tokens.spaceS
                        Rectangle {
                            width: parent.width
                            height: 1
                            color: Tokens.line
                        }
                        Item {
                            width: parent.width
                            height: factValue.implicitHeight
                            Words {
                                id: factName
                                width: undefined
                                anchors.left: parent.left
                                text: fact.modelData[0]
                            }
                            Words {
                                id: factValue
                                anchors.left: factName.right
                                anchors.leftMargin: Tokens.spaceM
                                anchors.right: parent.right
                                horizontalAlignment: Text.AlignRight
                                wrapMode: Text.Wrap
                                text: fact.modelData[1]
                                color: Tokens.textPrimary
                            }
                        }
                    }
                }
                Flow {
                    visible: page.buttons.length > 0
                    width: parent.width
                    spacing: Tokens.spaceS
                    Repeater {
                        model: page.buttons
                        delegate: PillButton {
                            required property var modelData
                            text: modelData.label
                            focused: page.activeFocus && page.onCard && actions.current === modelData.key
                        }
                    }
                }
            }
        }
    }
    component Words: Text {
        width: parent.width
        horizontalAlignment: Text.AlignLeft
        textFormat: Text.PlainText
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
    }

    // Only the moving between the buttons; the card draws them, because they may need two lines
    ButtonRow {
        id: actions
        visible: false
        buttons: page.buttons
        onPressed: (key) => {
            if (key === "search")
                page.search()
            else if (key === "stop")
                page.askStop()
            else if (key === "again")
                page.again()
            else if (key === "finder") {
                if (!page.ourFinder) {
                    Backend.handover("satfinder")
                    return
                }
                if (page.view === "manual") {
                    Session.finderAt = { slot: page.place.slot, pos: page.aerial ? 0 : page.place.pos, mhz: page.mhz, pol: page.pol, rate: page.rate, system: page.system }
                    Session.scanManual = true   // back from the finder: one frequency again
                }
                page.openScreen("FinderScreen")
            }
            else
                page.closeScreen()
        }
    }
    DishWindow { id: win }
    property alias scanWindow: win   // the screen tour checks it
    property alias actions: actions

    function askStop() {
        win.ask(qsTr("Stop the search?"), places.length > 1 && scan && scan.places.length > 1 ? qsTr("Channels of the satellites that are finished stay. The rest is not searched.") : qsTr("What was found so far is not kept."),
                [{ key: "no", label: qsTr("Go on") }, { key: "yes", label: qsTr("Stop") }], (key) => {
            if (key === "yes")
                Backend.dishRequest("stop", {})
        })
    }
    function open(r) {
        if (scan)
            return
        switch (r.key) {
        case "one": openManual(); break
        case "setup": openScreen("DishScreen"); break
        case "else": Backend.handover(places.some(p => p.kind === "satellite") ? "manualscan" : "scan"); break
        case "pol": pol = "HVLR"["HVLR".indexOf(pol) + 1] || "H"; break
        case "system": system = system === "DVB-S2" ? "DVB-S" : "DVB-S2"; break
        case "mhz":
        case "rate":
            if (at + 1 < rows.length)
                ++at
            else
                onCard = buttons.length > 0
            break
        case "place":
            if (view === "auto") {
                const now = Object.assign({}, without)
                now[r.place.id] = !now[r.place.id]
                without = now
            } else if (places.length > 1) {
                win.choose(qsTr("Where should the box search?"), places.map(p => ({ key: p.id, name: placeName(p), side: qsTr("Tuner %1").arg(TimerBook.ltr(p.letter)) })), place.id, (item) => {
                    if (item.key === place.id)
                        return
                    placeId = item.key
                    notice = ""
                    mhz = 0
                    rate = 0
                    begin()
                })
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "ok" && event.isAutoRepeat) {
            event.accepted = true
            return
        }
        if (win.handle(action)) {
            event.accepted = true
            return
        }
        if (win.shown)
            return   // Power and volume go to Main
        const forward = Language.rtl ? "left" : "right", backward = Language.rtl ? "right" : "left"
        if (action === "back") {
            if (running)
                askStop()
            else if (view === "manual" && !scan)
                [view, notice, at, onCard] = ["auto", "", Math.max(0, places.length), false]
            else
                return   // to Main, which returns to Settings
        } else if (action.startsWith("digit") && view === "manual" && !scan && !onCard && ["mhz", "rate"].includes(current.key)) {
            digit(Number(action.slice(5)))
        } else if (onCard && buttons.length > 0) {
            if (!actions.handle(action)) {
                if (!["up", "down", backward].includes(action))
                    return
                onCard = !!scan || rows.length === 0   // while it searches there is nothing to choose on the left
            }
        } else if (action === "ok") {
            open(current)
        } else if (action === "up" || action === "down") {
            onCard = false
            at = (at + (action === "up" ? -1 : 1) + rows.length) % Math.max(1, rows.length)
        } else if (action === forward) {
            onCard = buttons.length > 0
        } else {
            return
        }
        event.accepted = true
    }
}
