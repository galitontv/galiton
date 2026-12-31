import QtQuick
import NoNameOS

// Settings > Channels & tuner > Dish & tuners (DECISIONS "Dish setup" and "Plan for our own dish, signal finder and
// scan screens", docs/mockups/dish-setup-*.png): every tuner, how it is connected, which satellite on which input, and
// a live test before anything is saved. The box tests and saves (bridge dish.py). A setup these pages do not know
// (motor, Unicable, ...) is shown and never changed here: Enigma2's own screen stays one press away.
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)

    // "tuners", "how", "sats" (one, two or four inputs), "same" (as another tuner), "aerial"
    property string view: "tuners"
    property int slot: -1
    property int at: 0             // the row in focus
    property bool onCard: false    // the buttons of the card have the focus
    property bool touched: false   // a key was pressed since the test began: the focus stays where it is

    // What the viewer chooses, not saved yet
    property string how: ""
    property var chosen: ({})      // { A: position }, 0 = nothing on this input
    property int sameAs: -1
    property string country: ""
    property string region: ""
    property var lists: null       // the satellites or regions of this tuner
    property var pending: null     // a list to open as soon as `lists` is there

    property string testedWith: "" // what the last test tried
    property string notice: ""     // why a test did not start or stopped by itself
    property bool asking: false    // a test was asked for, the box has not answered yet
    property bool saving: false    // the same for Save and Put back
    property bool listing: false   // and for the lists

    readonly property var tuner: DishBook.tuner(slot) || ({ inputs: [], canSame: [], followers: [], letter: "", kind: "", how: "" })
    readonly property var state: DishBook.state
    readonly property bool testing: asking || DishBook.job === "test" && state.slot === slot
    // The answers belong to what is on the page now
    readonly property var answers: !asking && state.slot === slot && testedWith !== "" && testedWith === setupKey ? Array.from(state.inputs || []) : []
    readonly property bool tested: !testing && answers.length > 0 && answers.every(i => i.state !== "waiting" && i.state !== "testing")
    readonly property bool allFound: tested && answers.every(i => i.state === "found")
    readonly property var better: tested && how !== "same" ? state.suggest || null : null
    readonly property bool crossed: better !== null && state.crossed === true && answers.length === 2
    readonly property var ports: how === "one" ? ["A"] : how === "two" ? ["A", "B"] : how === "four" ? ["A", "B", "C", "D"] : []
    readonly property var picked: ports.filter(p => chosen[p] > 0)
    readonly property bool complete: view === "sats" ? picked.length > 0 : view === "same" ? sameAs >= 0 : region !== ""
    readonly property string setupKey: JSON.stringify(fields())

    function fields() {
        const inputs = {}
        for (const p of picked)
            inputs[p] = chosen[p]
        return view === "sats" ? { slot: slot, how: how, inputs: inputs }
            : view === "same" ? { slot: slot, how: "same", sameAs: sameAs } : { slot: slot, how: "aerial", region: region }
    }
    function satAt(pos) {
        const all = (lists && lists.satellites || []).concat(Array.from(tuner.inputs || []))
        const found = all.find(s => s.pos === pos)
        const i = answers.find(a => a.other && a.other.pos === pos)
        return found || (i ? i.other : null)
    }

    // ---- The rows of each view ----
    readonly property var rows: {
        const list = []
        if (view === "tuners") {
            for (const t of DishBook.tuners)
                list.push({ key: "tuner", tuner: t, mark: t.letter, name: DishBook.name(t), text: DishBook.summary(t),
                            label: !DishBook.ours(t) ? qsTr("Enigma2") : t.how === "new" || t.how === "nothing" ? qsTr("Not set up") : qsTr("Set up"),
                            tone: DishBook.ours(t) && t.how !== "new" && t.how !== "nothing" ? Tokens.ok : Tokens.textSecondary })
            list.push({ key: "scan", icon: "search", name: qsTr("Search for channels"), text: qsTr("After a change: finds new and moved channels") })
            if (Backend.dish.before)
                list.push({ key: "before", icon: "undo", name: qsTr("Put back the setup from before"), text: qsTr("Undoes the last change of tuner %1").arg(DishBook.letter(Backend.dish.before.slot)) })
            list.push({ key: "else", icon: "external", name: qsTr("Something else"), text: qsTr("If this page does not work for you: Enigma2's own screen") })
        } else if (view === "how") {
            const now = (key) => tuner.how === key ? qsTr("Now") : ""
            if (tuner.kind === "satellite") {
                list.push({ key: "one", mark: "1", name: qsTr("One satellite"), text: qsTr("One cable straight from the dish"), label: now("one") },
                          { key: "two", mark: "2", name: qsTr("Two satellites with a switch"), text: qsTr("The small box where two cables become one (DiSEqC)"), label: now("two") },
                          { key: "four", mark: "4", name: qsTr("Up to four satellites with a switch"), text: qsTr("The same switch with four inputs"), label: now("four") })
                if ((tuner.canSame || []).length > 0)
                    list.push({ key: "same", mark: "=", name: qsTr("Same as another tuner"), text: qsTr("Both cables come from the same dish"), label: now("same") })
            } else {
                list.push({ key: "aerial", icon: "wifi", name: qsTr("Aerial"), text: qsTr("TV from a transmitter near you (DVB-T)"), label: now("aerial") })
            }
            list.push({ key: "nothing", mark: "–", name: qsTr("Nothing connected"), text: qsTr("The box leaves this tuner alone"), label: now("nothing") },
                      { key: "else", icon: "external", name: qsTr("Something else"),
                        text: tuner.kind === "satellite" ? qsTr("Motor, one-cable system (Unicable), special parts: Enigma2's own screen") : qsTr("Cable TV, special parts: Enigma2's own screen") })
        } else if (view === "sats") {
            for (const p of ports) {
                const s = satAt(chosen[p]), i = answers.find(a => a.input === p), number = ports.indexOf(p) + 1
                const title = s ? DishBook.sat(s) : chosen[p] === 0 ? qsTr("Nothing on this input") : qsTr("Choose a satellite")
                list.push({ key: "input", port: p, mark: String(number), name: how === "one" ? title : qsTr("Input %1: %2").arg(number).arg(title),
                            text: i && i.state === "other" ? qsTr("The signal is from %1").arg(DishBook.sat(i.other)) : s ? TimerBook.own(s.name) : "",
                            label: s && i ? stateText(i) : "", tone: i ? stateTone(i) : Tokens.textSecondary })
            }
            if (better)
                list.push(crossed ? { key: "swap", icon: "swap", name: qsTr("Swap the two inputs"), text: qsTr("They look crossed: one press puts them right") }
                                  : { key: "swap", icon: "swap", name: qsTr("Use what the box found"),
                                      text: Object.keys(better).map(p => ({ p: p, s: satAt(better[p]) })).filter(b => b.s).map(b => DishBook.sat(b.s)).join("  ·  ") })
        } else if (view === "same") {
            for (const other of tuner.canSame || []) {
                const t = DishBook.tuner(other)
                if (t)
                    list.push({ key: "as", slot: other, mark: t.letter, name: qsTr("Same as tuner %1").arg(TimerBook.ltr(t.letter)), text: DishBook.summary(t),
                                label: other === sameAs ? qsTr("Chosen") : "" })
            }
        } else {
            list.push({ key: "country", icon: "list", name: qsTr("Country"), text: country || qsTr("Choose your country") },
                      { key: "region", icon: "wifi", name: qsTr("Region"), text: region !== "" ? DishBook.region(region) : qsTr("Choose your region"),
                        label: answers.length ? stateText(answers[0]) : "", tone: answers.length ? stateTone(answers[0]) : Tokens.textSecondary })
        }
        return list
    }
    readonly property var current: rows[Math.max(0, Math.min(at, rows.length - 1))] || ({ key: "" })

    function stateText(i) {
        switch (i.state) {
        case "testing": return qsTr("Testing…")
        case "found": return qsTr("Found")
        case "signal": return qsTr("Signal")
        case "other": return qsTr("Other satellite")
        case "none": return qsTr("No signal")
        }
        return testing ? qsTr("Waiting") : ""
    }
    function stateTone(i) {
        return i.state === "found" ? (DishBook.weak(i, tuner.kind === "aerial") ? Tokens.warn : Tokens.ok) : i.state === "waiting" ? Tokens.textSecondary : Tokens.warn
    }

    // ---- The card on the other side ----
    readonly property bool testCard: ["sats", "same", "aerial"].includes(view)
    readonly property string cardTitle: {
        if (testCard)
            return crossed ? qsTr("The inputs look crossed") : qsTr("Live test")
        return current.name || ""
    }
    readonly property string cardText: {
        if (testCard) {
            if (!complete)
                return view === "aerial" ? qsTr("Choose your country and region first.") : qsTr("Choose a satellite first.")
            if (testing)
                return qsTr("Live TV stops during the test and comes back afterwards. Nothing is saved yet.")
            if (!tested)
                return qsTr("The test shows whether the signal is right. Live TV stops meanwhile and comes back afterwards. Nothing is saved yet.")
            if (crossed)
                return qsTr("The box found both satellites, but each on the other input. Swap them here: no need to climb on the roof.") + "\n\n"
                    + qsTr("If you go on without swapping, many channels will stay black.")
            if (answers.some(i => i.state === "other"))
                return better ? qsTr("At least one input receives another satellite. Choose \"Use what the box found\", or look at the cables.")
                              : qsTr("At least one input receives another satellite. Look at the cables, or choose the satellite the box names.")
            if (answers.every(i => i.state === "none"))
                return view === "aerial" ? qsTr("No signal from this region. Is the aerial plugged into this tuner, and is it the right region?")
                    : qsTr("No signal. Is the cable plugged into this tuner, and does the dish point at the satellite? The signal finder helps you to turn it.")
            if (answers.some(i => i.state === "none"))
                return qsTr("One input has no signal. Look at its cable, or choose \"Nothing on this input\".")
            if (answers.some(i => i.state === "signal"))
                return qsTr("There is a signal, but the satellite did not say its name. Save it and look whether your channels come.")
            if (answers.some(i => DishBook.weak(i, view === "aerial")))
                return view === "aerial" ? qsTr("Found, but the signal looks weak: the picture may break up. The signal finder helps you to turn the aerial a little.")
                    : qsTr("Found, but the signal looks weak: the picture may break up in rain. The signal finder helps you to turn the dish a little.")
            return qsTr("Everything is right. Press Save to keep it.")
        }
        switch (current.key) {
        case "tuner": {
            const t = current.tuner
            if (t.how === "special" && t.special === "kinds")
                return qsTr("This tuner can be a satellite, aerial or cable tuner. Press OK to open Enigma2's own screen for it.")
            if (t.how === "special")
                return qsTr("This page shows it, but does not change it. Press OK to open Enigma2's own screen for it.")
            if (t.kind === "cable" || t.how === "cable")
                return qsTr("Cable TV is set up in Enigma2's own screen. Press OK to open it.")
            if (t.kind === "aerial")
                return qsTr("Press OK to choose your country and region.")
            return qsTr("Press OK to change which satellites your dish receives and how it is connected.")
        }
        case "scan": return qsTr("Searches the satellites and the aerial you have set up. Your channels and favourites stay.")
        case "before": return qsTr("The setup this tuner had before the last Save on this page. Your channels stay as they are.")
        case "one": return qsTr("For a dish with one head. You choose the satellite next.")
        case "two": return qsTr("Most dishes with two heads use this. You choose the satellite for each input next.") + "\n\n"
            + qsTr("Not sure? Choose this one. The box then tests both inputs and shows what it finds.")
        case "four": return qsTr("For a switch with four inputs, or a dish with three or four heads. Inputs without a cable can stay empty.")
        case "same": return qsTr("For a second cable from the same dish. The tuner gets the same satellites, so you can watch one channel and record another.")
        case "aerial": return qsTr("You choose your country and region, then the box looks for a signal.")
        case "nothing": return qsTr("For a tuner without a cable. The box does not try to use it, so channels start on the right tuner.")
        case "else": return qsTr("The receiver's own tuner screen, with every setting. Changes there are not tested first. Exit brings you back.")
        }
        return ""
    }
    readonly property var facts: {
        if (view !== "tuners" || current.key !== "tuner")
            return []
        const t = current.tuner, list = []
        for (const s of t.inputs || [])
            list.push([t.how === "one" ? qsTr("Satellite") : qsTr("Input %1").arg(DishBook.ports.indexOf(s.input) + 1), DishBook.sat(s)])
        const ways = { one: qsTr("Straight from the dish"), two: qsTr("Switch, 2 inputs"), four: qsTr("Switch, 4 inputs") }
        if (ways[t.how])
            list.push([qsTr("Connected"), ways[t.how]])
        if (t.how === "aerial")
            list.push([qsTr("Country"), TimerBook.own(t.countryName || "–")], [qsTr("Region"), DishBook.region(t.region)])
        if (t.how === "same")
            list.push([qsTr("Connected"), DishBook.summary(t)])
        list.push([qsTr("Tuner"), TimerBook.own(t.name)])
        return list
    }
    // The test: a line and a bar for each input
    readonly property var bars: {
        if (!testCard || !testing && answers.every(i => i.state === "waiting"))
            return []
        const source = view === "same" ? (DishBook.tuner(sameAs) || { inputs: [] }).inputs : []
        return answers.map((i, n) => {
            const s = view === "same" ? Array.from(source).find(x => x.input === i.input) : satAt(chosen[i.input])
            const single = view === "aerial" || answers.length === 1 && (how === "one" || view === "same")
            const value = i.state === "found" || i.state === "signal" || i.state === "other"
                ? DishBook.percent(i.quality) + (typeof i.snr === "number" ? "  ·  " + TimerBook.ltr(i.snr.toFixed(1) + " dB") : "")
                : i.state === "testing" && i.total ? qsTr("%1 of %2").arg(i.done + 1).arg(i.total) : stateText(i)
            return { name: view === "aerial" ? (i.mhz ? qsTr("Aerial") + "  ·  " + TimerBook.ltr(i.mhz + " MHz") : qsTr("Aerial"))
                         : single ? DishBook.sat(s) : qsTr("Input %1").arg(DishBook.ports.indexOf(i.input) + 1) + "  ·  " + DishBook.sat(s),
                     value: value, part: (i.quality || 0) / 100, tone: stateTone(i) }
        })
    }
    readonly property var buttons: {
        if (!testCard || !complete || saving)
            return []
        const save = { key: "save", label: allFound ? qsTr("Save") : qsTr("Save anyway") }, cancel = { key: "cancel", label: qsTr("Cancel") }
        if (testing)
            return [{ key: "stop", label: qsTr("Stop the test") }]
        if (testedWith !== setupKey)
            return [{ key: "test", label: qsTr("Test") }, cancel]
        return [save, { key: "test", label: qsTr("Test again") }, cancel]
    }
    onButtonsChanged: {
        if (!buttons.some(b => b.key === actions.current))
            actions.current = buttons.length ? (buttons.find(b => b.key === "test") || buttons[0]).key : ""
        if (buttons.length === 0)
            onCard = false
    }

    // ---- Moving between the views ----
    function stopTest() {   // also one that has not begun yet
        if (asking || DishBook.job === "test")
            Backend.dishRequest("stop", {})
    }
    function show(name, row) {
        stopTest()
        pending = null
        view = name
        at = Math.max(0, row)
        onCard = false
        notice = ""
        testedWith = ""
    }
    function openTuner(t) {
        if (!DishBook.ours(t) || t.how === "cable") {
            Backend.handover("tuners")
            return
        }
        slot = t.slot
        lists = null
        askLists()
        const now = {}
        for (const s of t.inputs || [])
            now[s.input] = s.pos
        chosen = now
        sameAs = t.how === "same" ? t.sameAs : -1
        country = t.countryName || ""
        region = t.region || ""
        show("how", 0)
        at = Math.max(0, rows.findIndex(r => r.key === t.how))
    }
    function backToTuners() { show("tuners", DishBook.tuners.findIndex(t => t.slot === slot)) }
    function goBack() {
        if (view === "how")
            backToTuners()
        else {
            const key = view === "sats" ? how : view
            show("how", 0)
            at = Math.max(0, rows.findIndex(r => r.key === key))
        }
    }

    // ---- Choosing ----
    function askLists() { listing = Backend.dishRequest("lists", { slot: slot }) }
    function whenListed(open) {
        if (lists) {
            open()
            return
        }
        notice = ""
        pending = open
        if (!listing)
            askLists()
        if (!listing)
            noLists("no answer")
    }
    function noLists(why) {   // OK asks again
        listing = false
        if (pending)
            notice = DishBook.why(why, "")
        pending = null
    }
    function pickSatellite(port) {
        whenListed(() => {
            const all = Array.from(lists.satellites), usual = Array.from(lists.usual).map(p => all.find(s => s.pos === p))
            const elsewhere = (pos) => ports.find(p => p !== port && chosen[p] === pos)
            const items = usual.concat(all.filter(s => !usual.includes(s))).map(s => ({
                key: s.pos, name: TimerBook.own(s.name),
                side: TimerBook.ltr(s.at) + (elsewhere(s.pos) ? "  ·  " + qsTr("Input %1").arg(ports.indexOf(elsewhere(s.pos)) + 1) : "") }))
            if (how !== "one")
                items.unshift({ key: 0, name: qsTr("Nothing on this input"), side: "" })
            win.choose(how === "one" ? qsTr("Which satellite?") : qsTr("Which satellite is on input %1?").arg(ports.indexOf(port) + 1), items,
                       chosen[port] === undefined ? items[how === "one" ? 0 : 1].key : chosen[port], (item) => {
                const now = Object.assign({}, chosen), other = item.key > 0 ? elsewhere(item.key) : undefined
                now[port] = item.key
                if (other)
                    delete now[other]   // one satellite is on one input only: choose that one again
                chosen = now
                const empty = ports.findIndex(p => chosen[p] === undefined)
                if (empty >= 0) {
                    if (testing)
                        Backend.dishRequest("stop", {})
                    at = empty
                } else {
                    test()
                }
            })
        })
    }
    function pickCountry() {
        whenListed(() => {
            const names = Array.from(new Set(Array.from(lists.regions).map(r => r.countryName || "")))
            names.sort((a, b) => a === "" ? 1 : b === "" ? -1 : a.localeCompare(b))
            win.choose(qsTr("Which country?"), names.map(n => ({ key: n, name: n !== "" ? TimerBook.own(n) : qsTr("Lists for several countries"), side: "" })), country, (item) => {
                if (item.key !== country)
                    region = ""
                country = item.key
                pickRegion()
            })
        })
    }
    function pickRegion() {
        whenListed(() => {
            const items = Array.from(lists.regions).filter(r => (r.countryName || "") === country).map(r => ({ key: r.region, name: DishBook.region(r.region), side: "" }))
            const take = (item) => { region = item.key; at = 1; test() }
            if (items.length === 1)
                take(items[0])
            else if (items.length > 1)
                win.choose(qsTr("Which region?"), items, region, take)
        })
    }

    // ---- Test, save, put back ----
    function test() {
        if (!complete)
            return
        if (view === "sats") {   // an input without an answer is saved as empty: the page says so before Save is there
            const all = {}
            for (const p of ports)
                all[p] = chosen[p] || 0
            chosen = all
        }
        notice = ""
        touched = false
        testedWith = setupKey
        asking = Backend.dishRequest("test", fields())
        if (asking)
            onCard = true
        else
            noTest("no answer")
    }
    function noTest(why) {   // the answers from before belong to another choice
        asking = false
        testedWith = ""
        notice = DishBook.why(why, "test")
    }
    function write(what, fields) {
        saving = Backend.dishRequest(what, fields)
        if (!saving)
            win.tell(what === "save" ? qsTr("Not saved") : qsTr("Nothing has been changed"), DishBook.why("no answer", ""))
    }
    function searchChannels() {
        Session.scanManual = false
        openScreen("ScanScreen")
    }

    // A moment later: everything that follows from the answers is up to date then
    onTestedChanged: Qt.callLater(focusResult)
    function focusResult() {
        if (!tested || touched || win.shown)
            return
        if (better) {
            onCard = false
            at = rows.findIndex(r => r.key === "swap")
        } else if (allFound) {
            actions.current = "save"
        }
    }

    Component.onCompleted: Backend.loadDish()
    Component.onDestruction: stopTest()
    Connections {
        target: Backend
        function onHandoverChanged() {
            if (Backend.handoverScreen === "") {   // Enigma2's own screen may have changed it
                page.show("tuners", page.at)
                Backend.loadDish()
            }
        }
        function onHandoverFailed(screen, error) {
            if (screen === "tuners")
                win.tell(qsTr("Enigma2's screen did not open"), error === "no tuner set up" ? qsTr("Set up a tuner first.") : qsTr("Try again in a moment."))
        }
        function onDishStateChanged() {
            const now = Backend.dishState, last = now.last
            if (!now.job && page.testedWith !== "" && last && last.job === "test" && last.why !== "done")
                page.notice = DishBook.why(last.why, "test")
        }
        function onDishDone(what, ok, answer) {
            if (what === "lists") {
                if (!ok) {
                    page.noLists(answer.error)
                } else if (answer.slot === page.slot) {   // not the late one of another tuner
                    page.listing = false
                    page.lists = answer
                    const open = page.pending
                    page.pending = null
                    if (open)
                        open()
                }
            } else if (what === "test") {
                if (ok)
                    page.asking = false
                else
                    page.noTest(answer.error)
            } else if (what === "save") {
                page.saving = false
                if (!ok) {
                    win.tell(qsTr("Not saved"), DishBook.why(answer.error, "save"))
                    return
                }
                const connected = page.testCard
                page.backToTuners()
                if (connected)
                    win.ask(qsTr("Saved"), qsTr("Search for channels now? Your channels and favourites stay."),
                            [{ key: "scan", label: qsTr("Search now") }, { key: "later", label: qsTr("Later") }], (key) => {
                        if (key === "scan")
                            page.searchChannels()
                    })
            } else if (what === "putBack") {
                page.saving = false
                if (ok)
                    page.at = 0
                win.tell(ok ? qsTr("The setup from before is back") : qsTr("Nothing has been changed"),
                         ok ? qsTr("Your channels are as they were.") : DishBook.why(answer.error, "putBack"))
            }
        }
    }

    ScreenFrame {
        anchors.fill: parent
        background: "dimmed"
        showLogo: false
        crumb: page.view === "tuners" ? DishBook.crumb : DishBook.crumb + " › " + qsTr("Dish & tuners")
        title: page.view === "tuners" ? qsTr("Dish & tuners") : page.view === "how" ? qsTr("How is tuner %1 connected?").arg(TimerBook.ltr(page.tuner.letter))
            : page.view === "sats" ? qsTr("Tuner %1: your satellites").arg(TimerBook.ltr(page.tuner.letter))
            : page.view === "same" ? qsTr("Tuner %1: same dish as").arg(TimerBook.ltr(page.tuner.letter)) : qsTr("Tuner %1: your region").arg(TimerBook.ltr(page.tuner.letter))
        hints: {
            if (win.mode === "list")
                return [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Return")]]
            const ok = page.onCard || page.view === "how" ? qsTr("Choose") : page.current.key === "swap" && page.crossed ? qsTr("Swap")
                : page.view === "sats" && page.chosen[page.current.port] > 0 ? qsTr("Choose another satellite") : page.view === "tuners" && page.current.key === "tuner" ? qsTr("Change") : qsTr("Choose")
            return [["OK", ok], [qsTr("Back"), page.view === "tuners" && !DishBook.fromSetup ? qsTr("Settings") : qsTr("Return")]]
        }

        Item {
            id: side
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1096
            ListView {
                id: list
                readonly property bool scrolls: count * 120 > side.height
                anchors.fill: parent
                anchors.margins: -14   // room for the focus ring, which a scrolling list would cut off
                anchors.bottomMargin: 0
                clip: scrolls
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
                    id: place
                    required property int index
                    readonly property var r: page.rows[index] || page.current
                    width: list.width
                    height: 104
                    z: row.focused ? 1 : 0
                    DishRow {
                        id: row
                        x: 14
                        width: side.width - Tokens.spaceS
                        focused: page.activeFocus && !page.onCard && place.index === page.at
                        mark: place.r.mark || ""
                        icon: place.r.icon || ""
                        name: place.r.name || ""
                        text: place.r.text || ""
                        label: place.r.label || ""
                        tone: place.r.tone || Tokens.textSecondary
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
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    text: page.cardTitle
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSubtitle + 4
                    font.weight: Tokens.weightSemibold
                }
                Repeater {
                    model: page.bars.length
                    delegate: Column {
                        id: bar
                        required property int index
                        readonly property var b: page.bars[index] || ({ name: "", value: "", part: 0, tone: Tokens.ok })
                        width: card.width
                        spacing: 10
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: bar.b.name
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                        Item {
                            width: parent.width
                            height: value.implicitHeight
                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: value.left
                                anchors.rightMargin: Tokens.spaceM
                                anchors.verticalCenter: parent.verticalCenter
                                height: 14
                                radius: 7
                                color: Tokens.withAlpha(Tokens.track, 0.12)
                                Rectangle {
                                    anchors.left: parent.left
                                    width: Math.max(bar.b.part > 0 ? parent.height : 0, parent.width * bar.b.part)
                                    height: parent.height
                                    radius: 7
                                    color: bar.b.tone
                                }
                            }
                            Text {
                                id: value
                                anchors.right: parent.right
                                text: bar.b.value
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                                font.weight: Tokens.weightMedium
                            }
                        }
                    }
                }
                Text {
                    visible: page.notice !== "" && page.testCard
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    text: page.notice
                    color: Tokens.warn
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    lineHeight: 1.2
                    text: page.cardText
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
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
                            height: Math.max(factName.implicitHeight, factValue.implicitHeight)
                            Text {
                                id: factName
                                anchors.left: parent.left
                                text: fact.modelData[0]
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                            Text {
                                id: factValue
                                anchors.left: factName.right
                                anchors.leftMargin: Tokens.spaceM
                                anchors.right: parent.right
                                horizontalAlignment: Text.AlignRight
                                wrapMode: Text.Wrap
                                textFormat: Text.PlainText
                                text: fact.modelData[1]
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                        }
                    }
                }
                Flow {   // three buttons in French need two lines
                    id: buttonLines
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

    // Only the moving between the buttons; the card draws them, because they may need two lines
    ButtonRow {
        id: actions
        visible: false
        buttons: page.buttons
        onPressed: (key) => {
            if (key === "test")
                page.test()
            else if (key === "stop")
                Backend.dishRequest("stop", {})
            else if (key === "save")
                page.write("save", page.fields())
            else
                page.backToTuners()
        }
    }

    DishWindow { id: win }
    property alias dishWindow: win   // the screen tour checks it
    property alias actions: actions

    function open(r) {
        switch (r.key) {
        case "tuner": openTuner(r.tuner); break
        case "scan": searchChannels(); break
        case "before":
            win.ask(qsTr("Put back the setup from before?"), qsTr("Tuner %1 gets the setup it had before the last change.").arg(DishBook.letter(Backend.dish.before.slot)),
                    [{ key: "yes", label: qsTr("Put back") }, { key: "no", label: qsTr("Cancel") }], (key) => {
                if (key === "yes")
                    write("putBack", {})
            })
            break
        case "one":
        case "two":
        case "four":
            how = r.key
            show("sats", 0)
            at = Math.max(0, ports.findIndex(p => chosen[p] === undefined))
            if (picked.length === 0)
                pickSatellite("A")
            else
                onCard = picked.length === ports.length
            break
        case "same":
            if (!tuner.canSame.includes(sameAs))
                sameAs = tuner.canSame.length === 1 ? tuner.canSame[0] : -1
            show("same", tuner.canSame.indexOf(sameAs))
            onCard = sameAs >= 0
            break
        case "as":
            sameAs = r.slot
            test()
            break
        case "aerial":
            show("aerial", 0)
            if (region === "")
                pickCountry()
            else
                onCard = true
            break
        case "nothing":
            win.ask(qsTr("Nothing connected to tuner %1?").arg(TimerBook.ltr(tuner.letter)), qsTr("The box will not use this tuner any more. You can set it up again at any time."),
                    [{ key: "yes", label: qsTr("Save") }, { key: "no", label: qsTr("Cancel") }], (key) => {
                if (key === "yes")
                    write("save", { slot: slot, how: "nothing" })
            })
            break
        case "else": Backend.handover("tuners"); break
        case "input": pickSatellite(r.port); break
        case "country": pickCountry(); break
        case "region": country === "" && region === "" ? pickCountry() : pickRegion(); break
        case "swap":
            chosen = Object.assign({}, chosen, better)
            test()
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "ok" && (event.isAutoRepeat || asking)) {   // held down, or pressed twice: one Test, one Save
            event.accepted = true
            return
        }
        if (win.handle(action)) {
            event.accepted = true
            return
        }
        if (win.shown)
            return   // Power and volume go to Main
        touched = true
        const forward = Language.rtl ? "left" : "right", backward = Language.rtl ? "right" : "left"
        if (saving && ["ok", "back", "up", "down", "left", "right"].includes(action)) {
            // the box answers in a moment
        } else if (action === "back") {
            if (view === "tuners")
                return   // to Main, which returns to Settings
            goBack()
        } else if (onCard) {
            if (action === "up" || action === "down" || !actions.handle(action) && action === backward)
                onCard = false
            else if (!["ok", "left", "right"].includes(action))
                return
        } else if (action === "ok") {
            open(current)
        } else if (action === "up" || action === "down") {
            const next = at + (action === "up" ? -1 : 1)
            at = next < 0 ? rows.length - 1 : next >= rows.length ? 0 : next
        } else if (action === forward) {
            onCard = buttons.length > 0
        } else {
            return
        }
        event.accepted = true
    }
}
