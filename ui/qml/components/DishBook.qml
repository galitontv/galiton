pragma Singleton
import QtQuick
import NoNameOS

// The box's tuners in words, for our own pages Dish & tuners, Signal finder and Channel search (DECISIONS "Plan for our
// own dish, signal finder and scan screens"). Reads only; asking for something is Backend.dishRequest.
QtObject {
    id: book

    readonly property bool loaded: Backend.dish.loaded === true
    readonly property var tuners: Array.from(Backend.dish.tuners || [])
    readonly property var state: Backend.dishState
    readonly property string job: state.job || ""
    readonly property var ports: ["A", "B", "C", "D"]

    readonly property bool fromSetup: Session.setupReturn.step !== undefined   // the wizard opened the page
    readonly property string crumb: fromSetup ? qsTr("Setup") : qsTr("Settings › Channels & tuner")

    function tuner(slot) { return tuners.find(t => t.slot === slot) || null }
    function letter(slot) { const t = tuner(slot); return TimerBook.ltr(t ? t.letter : String.fromCharCode(65 + slot)) }
    // "Astra 19.2°E": the name keeps its direction, the position stays in one piece
    function sat(s) { return s ? TimerBook.ltr(s.short + " " + s.at) : "" }
    function percent(n) { return TimerBook.ltr(n + " %") }

    function name(t) {
        switch (t.kind) {
        case "satellite": return qsTr("Satellite tuner %1").arg(TimerBook.ltr(t.letter))
        case "aerial": return qsTr("Aerial tuner %1").arg(TimerBook.ltr(t.letter))
        case "cable": return qsTr("Cable tuner %1").arg(TimerBook.ltr(t.letter))
        }
        return qsTr("Tuner %1").arg(TimerBook.ltr(t.letter))
    }
    // One line: what is connected
    function summary(t) {
        const sats = Array.from(t.inputs || [])
        if (t.how === "special" && typeof t.sameAs === "number")   // copies a motor or another special setup
            return qsTr("Same dish as tuner %1").arg(letter(t.sameAs))
        switch (t.how) {
        case "one": return sats.length ? sat(sats[0]) : ""
        case "two":
        case "four":
            return sats.length === 1 ? qsTr("%1, with a switch").arg(sat(sats[0]))
                : sats.length === 2 ? qsTr("%1 and %2, with a switch").arg(sat(sats[0])).arg(sat(sats[1]))
                : qsTr("%n satellite(s), with a switch", "", sats.length)
        case "same": return qsTr("Same dish as tuner %1").arg(letter(t.sameAs))
        case "nothing": return qsTr("Nothing connected")
        case "new": return t.kind === "aerial" ? qsTr("Press OK to choose your region") : qsTr("Press OK to choose your satellites")
        case "aerial": return region(t.region)
        case "cable": return qsTr("Cable TV")
        }
        switch (t.special) {
        case "motor": return qsTr("Dish with a motor")
        case "unicable": return qsTr("One-cable system (Unicable)")
        case "kinds": return qsTr("Several kinds in one tuner")
        }
        return qsTr("Special setup")
    }
    // These pages change it; the rest is only shown, Enigma2's own screen changes it
    function ours(t) { return t.how !== "special" && (t.kind === "satellite" || t.kind === "aerial") }
    // What our signal finder can look at with this tuner: [{ pos }], 0 = an aerial. Nothing for special setups
    function places(t) {
        if (!t)
            return []
        if (t.kind === "aerial")
            return t.how === "aerial" ? [{ pos: 0 }] : []
        const from = t.how === "same" ? tuner(t.sameAs) : t
        return from && ["one", "two", "four"].includes(from.how) ? Array.from(from.inputs) : []
    }
    function region(text) { return text ? TimerBook.own(text) : "" }

    // Weak enough to say so. The box's own numbers differ from tuner to tuner, so only the clear cases
    function weak(i, aerial) {
        if (i.state !== "found" && i.state !== "signal")
            return false
        return !aerial && typeof i.snr === "number" ? i.snr < 7 : i.quality < 25
    }

    // Why the box did not start, or why it stopped by itself. "" = nothing to say
    function why(word, what) {
        switch (word) {
        case "recording": return qsTr("A recording is running and needs the tuner. Try again when it has finished.")
        case "recording soon": return qsTr("A recording starts in a few minutes. Try again when it has finished.")
        case "standby": return qsTr("The box went to standby.")
        case "pip": return qsTr("Close the small picture first.")
        case "streaming": return qsTr("Another device watches TV over your home network. Stop it first.")
        case "timeshift": return qsTr("Live TV is paused or behind. Go back to live TV first.")
        case "busy": return qsTr("The tuner is busy. Try again in a moment.")
        case "channel": return qsTr("The TV was switched to another channel meanwhile.")
        case "time": return qsTr("It took too long and was stopped.")
        case "screen": return qsTr("Enigma2 opened a screen of its own meanwhile.")
        case "followers": return qsTr("Another tuner uses the same dish as this one. Change that tuner first.")
        case "source": return qsTr("The tuner it shared the dish with has another setup now. Use Enigma2's own tuner screen.")
        case "not saved": return qsTr("The box could not save it. The setup from before stays.")
        case "nothing to put back": return qsTr("There is no older setup any more.")
        case "special": return qsTr("This tuner was changed in Enigma2's own screen meanwhile.")
        case "no answer": return qsTr("The box did not answer. Look at the setup again in a moment.")
        case "stop":
        case "saved":
        case "done":
        case "ui":
        case "": return ""
        }
        return qsTr("That did not work. Try again in a moment.")
    }
}
