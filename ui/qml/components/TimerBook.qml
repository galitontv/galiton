pragma Singleton
import QtQuick
import NoNameOS

// Enigma2's timers as the screens show them (Timers screen, the marks in the Guide, Home's Record button):
// which timer covers a programme, and every date, repeat, space and problem in words. Reads only; asking for a
// change is Backend.timerRequest.
QtObject {
    id: book

    readonly property bool loaded: Backend.timers.loaded === true
    readonly property var all: Backend.timers.timers || []
    readonly property var drive: Backend.timers.drive || ({})
    readonly property var margins: Backend.timers.margins || ({ before: 0, after: 0 })
    readonly property var uiLocale: Qt.locale(Language.code)

    // A channel is its first ten fields (Enigma2 may add a name after them); an internet one also needs its link part.
    // A channel of an IPTV account is "iptv:<account>:<key>", as it is.
    function isIptv(ref) { return String(ref || "").startsWith("iptv:") }
    function key(ref) {
        if (isIptv(ref))
            return String(ref)
        const parts = String(ref || "").split(":")
        return parts.slice(0, /^(4097|500[123])$/.test(parts[0]) ? 11 : 10).join(":").toUpperCase()
    }
    // The channel's own picture, "" for the name tile. To be read in a binding with Backend.revision / iptvRevision
    function picon(ref) {
        if (!ref)
            return ""
        if (!isIptv(ref))
            return Backend.channel(ref).picon || ""
        const parts = String(ref).split(":")
        return Backend.iptvPicon(Number(parts[1]), parts.slice(2).join(":"))
    }
    // Active timers per channel, so the Guide's many blocks look in a short list
    readonly property var byChannel: {
        const map = {}
        for (const t of all)
            if (t.state !== "done" && t.state !== "off")
                (map[key(t.ref)] = map[key(t.ref)] || []).push(t)
        return map
    }
    // Bit of a day in Enigma2's repeat number: Monday 1 ... Sunday 64
    function dayBit(date) { return 1 << ((date.getDay() + 6) % 7) }
    // The times this timer runs around `start`: its own, or for a repeating one the same clock time that day and
    // the day before (it may run over midnight). Clock changes: the clock time counts, as in Enigma2.
    function runs(t, start) {
        if (!t.repeated)
            return [[t.begin, t.end]]
        const first = new Date(t.begin * 1000), day = new Date(start * 1000), found = []
        for (const back of [0, 1]) {
            const b = new Date(day.getFullYear(), day.getMonth(), day.getDate() - back, first.getHours(), first.getMinutes(), first.getSeconds())
            if ((t.repeated & dayBit(b)) && b.getTime() / 1000 >= t.begin)
                found.push([b.getTime() / 1000, b.getTime() / 1000 + t.end - t.begin])
        }
        return found
    }
    // The timer that is for this programme, or null. The minutes before and after a recording reach into the
    // neighbours, so the middle counts: the programme's middle is recorded, or a short timer's middle is in it.
    // A reminder belongs to the programme it starts in.
    function forProgramme(ref, start, end) {
        const list = byChannel[key(ref)]
        if (!list || start === undefined)
            return null
        const middle = (start + end) / 2
        let reminder = null
        for (const t of list) {
            for (const [b, e] of runs(t, start)) {
                if (t.kind === "remind") {
                    if (b >= start && b < end)
                        reminder = t
                } else if ((b <= middle && middle < e) || ((b + e) / 2 >= start && (b + e) / 2 < end)) {
                    return t   // a recording says more than a reminder
                }
            }
        }
        return reminder
    }

    // ---- In words ----
    // Clock times stay left to right inside an Arabic line, and in one piece
    function ltr(text) { return "\u2066" + text.replace(/ /g, "\u00a0") + "\u2069" }
    // A title keeps its own direction and never turns the words around it
    function own(text) { return "\u2068" + text + "\u2069" }
    function clock(seconds) { return Qt.formatTime(new Date(seconds * 1000), "hh:mm") }
    function shortDay(jsDay) { return uiLocale.standaloneDayName(jsDay, Locale.ShortFormat) }
    function midnight(offset) {
        const d = new Date()
        return new Date(d.getFullYear(), d.getMonth(), d.getDate() + offset).getTime() / 1000
    }
    function dayText(seconds) {
        if (seconds >= midnight(0) && seconds < midnight(1))
            return qsTr("Today")
        if (seconds >= midnight(1) && seconds < midnight(2))
            return qsTr("Tomorrow")
        if (seconds >= midnight(-1) && seconds < midnight(0))
            return qsTr("Yesterday")
        const d = new Date(seconds * 1000)
        return shortDay(d.getDay()) + " " + d.getDate() + " " + uiLocale.monthName(d.getMonth(), Locale.ShortFormat)
    }
    function timesText(t) {
        return ltr(t.kind === "remind" ? clock(t.begin) : clock(t.begin) + " – " + clock(t.end))
    }
    function whenText(t) { return dayText(t.begin) + "  " + timesText(t) }
    function repeatText(mask) {
        if (!mask)
            return qsTr("Once")
        if (mask === 127)
            return qsTr("Every day")
        if (mask === 31)
            return qsTr("Mon–Fri", "every weekday")
        const names = []
        for (let i = 0; i < 7; ++i)
            if (mask & (1 << i))
                names.push(shortDay((i + 1) % 7))
        return names.length === 1 ? qsTr("Every %1", "a day of the week").arg(names[0]) : names.join(qsTr(", ", "between days"))
    }
    // "Today 20:47 – 22:40", or "Mon–Fri 20:47 – 22:40"
    function planText(t) { return t.repeated ? repeatText(t.repeated) + "  " + timesText(t) : whenText(t) }
    function name(t) { return t.name || t.channel || qsTr("Timer") }
    // "3 h 41 min", "2 days"
    function lengthText(seconds) {
        const minutes = Math.max(1, Math.round(seconds / 60))
        if (minutes >= 48 * 60)
            return qsTr("%n day(s)", "", Math.floor(minutes / 1440))
        return hoursText(minutes)
    }
    function hoursText(minutes) {
        const h = Math.floor(minutes / 60), m = minutes % 60
        return h === 0 ? qsTr("%1 min").arg(m) : m === 0 ? qsTr("%1 h").arg(h) : qsTr("%1 h %2 min").arg(h).arg(m)
    }
    // Why an IPTV recording gets no data (one word from the box, iptv_record.py), short enough for one or two lines
    function problemText(why) {
        switch (why) {
        case "starting": return qsTr("Starting: waiting for the stream")
        case "silent": return qsTr("The stream sends nothing. The box keeps trying.")
        case "ended": return qsTr("The stream broke off. The box opens it again; what was recorded is kept.")
        case "taken": return qsTr("Another device is using your IPTV account. The box keeps trying.")
        case "busy": return qsTr("Other recordings use all connections of this IPTV account.")
        case "expired": return qsTr("Your provider says this IPTV account has expired.")
        case "refused": return qsTr("The IPTV provider refuses the login.")
        case "full": return qsTr("The drive is full.")
        case "drive": return qsTr("The drive does not answer.")
        case "gone": return qsTr("The IPTV account or this channel is no longer on the box.")
        case "player": return qsTr("The ServiceApp plugin replaces Enigma2's own player, and it cannot record.")
        default: return qsTr("The box could not start it.")
        }
    }
    // It should record now, and no data comes
    function failing(t) { return !!t.problem && t.problem !== "starting" }
    function stateText(t, now) {
        if (t.problem)
            return failing(t) ? qsTr("Not recording") + "\n" + problemText(t.problem) : problemText(t.problem)
        switch (t.state) {
        case "running": return t.kind === "remind" ? qsTr("On now") : qsTr("Recording, ends in %1").arg(lengthText(t.end - now))
        case "off": return qsTr("Turned off: nothing happens")
        case "done": return t.late ? qsTr("Nothing was recorded: the box could not start it") : qsTr("Finished")
        }
        if (t.late)
            return drive.state === "none" ? qsTr("Not recording: no drive is connected")
                 : drive.state === "ok" && drive.free < 1e6 ? qsTr("Not recording") + "\n" + problemText("full") : qsTr("Not recording yet: the box keeps trying")
        return t.begin > now ? qsTr("Starts in %1").arg(lengthText(t.begin - now)) : qsTr("Starts now")
    }

    // ---- Space: about 4 GB for an hour of HD ----
    readonly property real hourBytes: 4e9
    readonly property bool lowSpace: drive.state === "ok" && drive.free < 2 * hourBytes
    function sizeText(bytes) {
        return ltr(bytes >= 1e12 ? (bytes / 1e12).toFixed(1) + " " + qsTr("TB")
                 : bytes >= 1e9 ? (bytes / 1e9).toFixed(bytes < 1e10 ? 1 : 0) + " " + qsTr("GB")
                 : Math.round(bytes / 1e6) + " " + qsTr("MB"))
    }
    function roomText(free) {
        const minutes = free / hourBytes * 60
        return hoursText(minutes >= 600 ? Math.round(minutes / 60) * 60 : Math.floor(minutes))
    }
    function spaceText() {
        if (drive.state === "none")
            return qsTr("No drive connected")
        if (drive.state !== "ok")
            return qsTr("Network drive")
        return qsTr("%1 free, about %2 of HD").arg(sizeText(drive.free)).arg(roomText(drive.free))
    }
}
