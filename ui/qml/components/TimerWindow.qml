import QtQuick
import NoNameOS

// The one window for Enigma2's timers (DECISIONS "Timers"; docs/mockups/timers-record.png and its sisters):
// Record or Remind a programme (Guide, Home), change a timer, add one by hand (Timers screen), and every answer of
// the box in plain words: no free tuner, no drive, an IPTV account with no connection left (DECISIONS "Recording IPTV
// channels"). The box decides; nothing is changed here.
// A screen puts one over itself, opens it with openProgramme / openTimer / openNew / askDelete, and passes the
// remote on: handle(action) is true when the window used the key.
Item {
    id: win
    anchors.fill: parent

    readonly property bool shown: mode !== ""
    property string mode: ""        // "", "edit", "conflict", "connection", "delete", "message"
    property var draft: ({})        // { kind, ref, channel, picon, name, description, eit, begin, end, repeated, wake }
    property var programme: null    // { title, start, end } when it comes from the guide
    property var timer: null        // the timer that is changed or deleted
    property bool byHand: false
    property var channels: []       // by hand: the channels to choose from, and the name of their list
    property int focusRow: -1       // -1: the buttons
    property string button: ""
    property string typed: ""       // digits of a time being typed
    property bool waiting: false    // the box has not answered yet
    property string messageTitle: ""
    property string messageText: ""
    property var conflict: []       // the timers in the way
    property int connections: 0     // what an IPTV account allows, when that is the reason (0: tuners)
    property var turnOff: []        // the ones the viewer gives up
    property var asked: ({ what: "", fields: {} })   // the last request, sent again after "Record this one instead"

    readonly property bool remind: draft.kind === "remind"
    readonly property bool iptv: TimerBook.isIptv(draft.ref)
    readonly property string picon: Backend.revision < 0 || Backend.iptvRevision < 0 ? "" : TimerBook.picon(draft.ref) || draft.picon || ""
    readonly property bool running: !!timer && (timer.state === "running" || timer.state === "prepared")
    readonly property bool noDrive: !remind && TimerBook.drive.state === "none" && !running
    readonly property bool soon: draft.begin <= Date.now() / 1000 + 60
    // "next day" beside the end: seen from the start; from now when it records right away or already runs (a programme
    // that began before midnight would else end "next day" although it ends today)
    readonly property bool endsNextDay: TimerBook.dayText(draft.end)
        !== TimerBook.dayText(running || (soon && !draft.repeated) ? Math.max(draft.begin, Date.now() / 1000) : draft.begin)
    readonly property bool severalInTheWay: mode === "conflict" && conflict.length > 1

    // ---- Opening ----
    function reset() {
        programme = null
        timer = null
        byHand = false
        focusRow = -1
        typed = ""
        waiting = false
        conflict = []
        connections = 0
        turnOff = []
        toast.hide()
        Backend.loadTimers()   // the drive may have come or gone
    }
    function draftOf(kind, channel) {
        return { kind: kind, ref: channel.ref || "", channel: channel.name || "", picon: channel.picon || "", name: "",
                 description: "", eit: null, begin: 0, end: 0, repeated: 0, wake: false }
    }
    // Red / Green on a programme of a channel. One that has a timer already opens that timer.
    function openProgramme(kind, channel, p) {
        reset()
        draft = draftOf(kind, channel)
        const now = Math.floor(Date.now() / 1000), known = p && p.start !== undefined
        if (kind === "remind" && iptv)
            return tell("iptv")
        if (!TimerBook.loaded)
            return tell("offline")
        const existing = known ? TimerBook.forProgramme(channel.ref, p.start, p.end) : null
        if (existing)
            return openTimer(existing)
        if (known && p.end <= now)
            return tell("past")
        if (kind === "remind" && !known)
            return tell("no guide")
        if (kind === "remind" && p.start <= now)
            return tell("started")
        const d = Object.assign({}, draft)
        if (known) {
            programme = { title: p.title, start: p.start, end: p.end }
            d.name = p.title || ""
            d.description = p.description || ""
            d.eit = p.eit === undefined ? null : p.eit
            d.begin = kind === "remind" ? p.start : p.start - TimerBook.margins.before * 60
            d.end = kind === "remind" ? p.start : p.end + TimerBook.margins.after * 60
        } else {
            d.begin = now - now % 60   // no guide data: two hours from now
            d.end = d.begin + 7200
        }
        draft = d
        edit()
    }
    function openTimer(t) {
        reset()
        if (t.state === "done")
            return askDelete(t)
        timer = t
        draft = { kind: t.kind, ref: t.ref, channel: t.channel, name: t.name,
                  description: "", eit: t.eit, begin: t.begin, end: t.end, repeated: t.repeated, wake: t.wake }
        edit()
        focusRow = 0
    }
    function recordable(channel) {
        return !/^(4097|500[123]):/.test(String(channel.ref))
    }
    // By hand: channels = the list to choose from (each { ref, name, picon, list: the name of its list }), at = where it starts
    function openNew(list, at) {
        reset()
        const start = list[Math.max(0, at)] || ({}), now = Math.floor(Date.now() / 1000)
        // Internet channels of Enigma2's own lists cannot be recorded: left out
        channels = Array.from(list).filter(recordable)
        const d = draftOf("record", channels.find(c => c.ref === start.ref) || channels[0] || ({}))
        draft = d
        if (!TimerBook.loaded)
            return tell("offline")
        if (channels.length === 0)
            return tell("no channels")
        byHand = true
        const begin = now - now % 3600 + 3600
        set({ begin: begin, end: begin + 3600 })
        edit()
        focusRow = 0
    }
    function askDelete(t) {
        reset()
        timer = t
        draft = { kind: t.kind, ref: t.ref, channel: t.channel, name: t.name,
                  begin: t.begin, end: t.end, repeated: t.repeated }
        mode = "delete"
        button = "cancel"
    }
    // On or off, at once: nothing to fill in
    function turn(t, on) {
        reset()
        timer = t
        draft = { kind: t.kind, ref: t.ref, channel: t.channel, name: t.name,
                  begin: t.begin, end: t.end, repeated: t.repeated }
        send("turn", { timer: key(t), on: on })
    }
    function edit() {
        mode = "edit"
        button = noDrive ? "cancel" : buttons.length > 0 ? buttons[0].key : ""
    }
    function close() {
        mode = ""
        waiting = false
    }
    // A message with OK only: our own reasons, or the box's answer
    function tell(error) {
        const remind = win.remind
        switch (error) {
        case "iptv":
            messageTitle = remind ? qsTr("No reminders for IPTV channels yet") : qsTr("This internet channel cannot be recorded")
            messageText = remind ? qsTr("At that time the box would open your IPTV account by itself. Many providers allow only one connection, and it may be in use somewhere else. Reminders work for satellite, cable and terrestrial channels.")
                                 : qsTr("It is an internet channel in Enigma2's own lists. Channels of your accounts in Apps › IPTV can be recorded, and satellite, cable and terrestrial channels.")
            break
        case "player":
            messageTitle = qsTr("IPTV cannot be recorded now")
            messageText = qsTr("The ServiceApp plugin replaces Enigma2's own player, and it cannot record. Turn that off in ServiceApp's settings, then try again. Nothing was saved.")
            break
        case "no drive":
            messageTitle = qsTr("No drive connected")
            messageText = qsTr("A recording needs a USB stick or a hard disk. Connect one to the box and try again. Nothing was saved.")
            break
        case "past":
            messageTitle = qsTr("This time is over")
            messageText = qsTr("Choose a programme or a time that is still to come.")
            break
        case "started":
            messageTitle = qsTr("This programme has already started")
            messageText = qsTr("Press OK on it in the Guide to watch it, or Red to record the rest of it.")
            break
        case "no guide":
            messageTitle = qsTr("No programme here")
            messageText = qsTr("A reminder needs a programme from the guide. You can also add one by hand in Settings › Recordings & media › Timers.")
            break
        case "double":
            messageTitle = qsTr("Already in your timers")
            messageText = qsTr("Another timer records this channel at that time.")
            break
        case "running":
            messageTitle = qsTr("A recording is running")
            messageText = qsTr("It cannot be turned off or replaced while it records. Stop it first in Timers. Nothing was changed.")
            break
        case "not running":
            messageTitle = qsTr("It is no longer recording")
            messageText = qsTr("Nothing was changed. Look at the list of timers again.")
            break
        case "timer not found":
            messageTitle = qsTr("This timer has just changed")
            messageText = qsTr("Nothing was changed. Look at the list of timers again.")
            break
        case "not in bouquets":
            messageTitle = qsTr("This channel is not in your channel lists")
            messageText = qsTr("Only channels from the box's own lists can be recorded.")
            break
        case "no channels":
            messageTitle = qsTr("No channel to choose from")
            messageText = qsTr("Watch a satellite, cable or terrestrial channel first, then add the timer.")
            break
        case "no tuner":
            messageTitle = qsTr("No tuner for this channel at that time")
            messageText = qsTr("The box cannot receive this channel then. Nothing was saved or changed.")
            break
        case "too many":
            messageTitle = qsTr("The list of timers is full")
            messageText = qsTr("Delete some old ones first.")
            break
        case "offline":
        case "no answer":
            messageTitle = qsTr("No answer from the box")
            messageText = error === "offline" ? qsTr("Recording needs the connection to the box. Try again in a moment.")
                                              : qsTr("Look at the list of timers to see what was saved.")
            break
        default:
            messageTitle = qsTr("That did not work")
            messageText = qsTr("The box refused it. Look at the list of timers to see what is saved.")
        }
        mode = "message"
        button = "ok"
    }

    // ---- Asking the box ----
    function key(t) { return { id: t.id, ref: t.ref, begin: t.begin } }
    function send(what, fields) {
        asked = { what: what, fields: fields }
        waiting = true
        patience.restart()
        if (!Backend.timerRequest(what, Object.assign({}, fields, turnOff.length > 0 ? { turnOff: turnOff.map(key) } : {}))) {
            waiting = false
            tell("offline")
        }
    }
    function save() {
        const d = draft, fields = { kind: d.kind, ref: d.ref, name: d.name, description: d.description, eit: d.eit,
                                    begin: d.begin, end: d.end, repeated: d.repeated, wake: d.wake }
        if (timer)
            send("change", Object.assign(fields, { timer: key(timer) }))
        else
            send("add", Object.assign(fields, { saveAnyway: noDrive && !soon }))
    }
    Timer {
        id: patience   // a lost answer never holds the remote
        interval: 15000
        onTriggered: if (win.waiting) { win.waiting = false; win.tell("no answer") }
    }
    Connections {
        target: Backend
        enabled: win.waiting
        function onTimerDone(what, ok, answer) {
            if (what !== win.asked.what)
                return
            win.waiting = false
            if (ok) {
                win.say(what, (answer.timer || {}).state === "waiting" && !win.iptv)
                win.close()
            } else if (answer.error === "conflict" && (answer.conflict || []).length > 0) {
                win.conflict = answer.conflict
                win.connections = answer.connections || 0
                win.mode = "conflict"
                win.focusRow = -1
                win.button = "keep"
            } else if (answer.error === "connection") {
                win.connections = answer.connections || 1
                win.mode = "connection"
                win.focusRow = -1
                win.button = "keep"
            } else {
                win.tell(answer.error === "conflict" ? "no tuner" : answer.error)
            }
        }
    }

    // ---- What it says when it is done, for a few seconds ----
    // waits: the box answered, but could not start a recording that should run now (no signal, no free tuner)
    function say(what, waits) {
        const d = draft, name = TimerBook.own(d.name || d.channel), when = TimerBook.planText(d)
        let text = what === "delete" ? qsTr("Deleted: %1").arg(name)
              : what === "stop" ? qsTr("Stopped. What was recorded so far is kept.") + "\n" + name
              : what === "turn" ? (asked.fields.on ? qsTr("Turned on: %1").arg(name) : qsTr("Turned off: %1").arg(name))
              : what === "change" ? qsTr("Saved: %1").arg(when) + "\n" + name
              : remind ? qsTr("Reminder set: %1").arg(when) + "\n" + name
              : waits && d.begin <= Date.now() / 1000 ? qsTr("Not recording yet: the box tries again until %1").arg(TimerBook.ltr(TimerBook.clock(d.end))) + "\n" + name
              : d.begin <= Date.now() / 1000 && !d.repeated ? (iptv ? qsTr("Starting the recording, until %1") : qsTr("Recording now, until %1"))
                                                                  .arg(TimerBook.ltr(TimerBook.clock(d.end))) + "\n" + name
              : qsTr("Will be recorded: %1").arg(when) + "\n" + name
        if (turnOff.length > 0)
            text += "\n" + qsTr("Turned off: %1").arg(turnOff.map(t => TimerBook.own(TimerBook.name(t))).join(", "))
        toast.show(text, remind)
    }

    // ---- Rows ----
    readonly property var rows: {
        const d = draft, out = []
        if (mode === "conflict")
            return severalInTheWay ? conflict : []
        if (mode !== "edit")
            return out
        const early = programme ? Math.round((programme.start - d.begin) / 60) : 0
        const late = programme ? Math.round((d.end - programme.end) / 60) : 0
        const ends = { key: "end", label: qsTr("Ends"), value: timeValue("end"),
                       note: endsNextDay ? qsTr("next day") : late > 0 && late <= 60 ? qsTr("%1 min late").arg(late) : "" }
        if (running)
            return remind ? [] : [ends]
        if (byHand) {
            if (!iptv)   // no reminders for them
                out.push({ key: "kind", label: qsTr("What it does"), value: remind ? qsTr("Remind") : qsTr("Record"), note: "" })
            out.push({ key: "channel", label: qsTr("Channel"), value: d.channel, note: "" })
        }
        if (byHand || timer)
            out.push({ key: "day", label: qsTr("Day"), value: TimerBook.dayText(d.begin), note: "" })
        out.push({ key: "begin", label: remind ? qsTr("Switches at") : qsTr("Starts"), value: timeValue("begin"),
                   note: remind ? (programme && early === 0 ? qsTr("when it starts") : "") : soon && !d.repeated ? qsTr("right away")
                       : early > 0 && early <= 60 ? qsTr("%1 min early").arg(early) : "" })
        if (!remind)
            out.push(ends)
        out.push({ key: "repeat", label: qsTr("Repeat"), value: TimerBook.repeatText(d.repeated), note: "" })
        if (remind)
            out.push({ key: "wake", label: qsTr("If the box is in standby"), value: d.wake ? qsTr("Wake up") : qsTr("Stay in standby"), note: "" })
        return out
    }
    function timeValue(which) {
        const row = focusRow >= 0 && typed !== ""
        if (row && typedKey === which)
            return TimerBook.ltr((typed + "––––").slice(0, 2) + ":" + (typed + "––––").slice(2, 4))
        const now = which === "begin" && soon && !remind && !draft.repeated && !timer ? Date.now() / 1000 : 0   // recorded from now on
        return TimerBook.ltr(TimerBook.clock(Math.max(draft[which], now)))
    }
    property string typedKey: ""

    readonly property var buttons: {
        if (mode === "message")
            return [{ key: "ok", label: qsTr("OK") }]
        if (mode === "delete")
            return [{ key: "delete", label: running ? qsTr("Stop and delete") : qsTr("Delete") }, { key: "cancel", label: qsTr("Cancel") }]
        if (mode === "connection")
            return [{ key: "closeLive", label: qsTr("Stop watching and record") }, { key: "keep", label: qsTr("Cancel") }]
        if (mode === "conflict") {
            if (conflict.length > 1)
                return [{ key: "keep", label: qsTr("Change nothing") }]
            const busy = conflict.length === 1 && (conflict[0].state === "running" || conflict[0].state === "prepared")
            return busy ? [{ key: "keep", label: qsTr("OK") }]
                 : [{ key: "keep", label: qsTr("Keep the other one") },
                    { key: "instead", label: remind ? qsTr("Remind me instead") : qsTr("Record this one instead") }]
        }
        if (mode !== "edit")
            return []
        const cancel = { key: "cancel", label: qsTr("Cancel") }
        if (timer) {
            const out = remind && running ? [] : [{ key: "save", label: qsTr("Save") }]
            if (timer.state === "running" && !remind)
                out.push({ key: "stop", label: qsTr("Stop recording") })
            if (timer.state !== "running" || timer.repeated || remind)
                out.push({ key: "delete", label: qsTr("Delete") })
            return out.concat([cancel])
        }
        if (noDrive)
            return soon ? [{ key: "cancel", label: qsTr("Close") }] : [{ key: "save", label: qsTr("Save anyway") }, cancel]
        return [{ key: "save", label: remind ? qsTr("Remind") : qsTr("Record") }, cancel]
    }

    // The drive came or went while the window is open: the buttons are others then
    onButtonsChanged: {
        if (buttons.length > 0 && !buttons.some(b => b.key === button))
            button = buttons[0].key
    }

    function set(values) { draft = Object.assign({}, draft, values) }
    function moveDays(seconds, days) {
        const d = new Date(seconds * 1000)
        d.setDate(d.getDate() + days)
        return Math.floor(d.getTime() / 1000)
    }
    // The same clock time, on the first day after `from`
    function nextClock(from, hours, minutes) {
        const d = new Date(from * 1000)
        d.setHours(hours, minutes, 0, 0)
        if (d.getTime() / 1000 <= from)
            d.setDate(d.getDate() + 1)
        return Math.floor(d.getTime() / 1000)
    }
    // A new day or a typed start: a timer keeps its length; a programme from the guide keeps its end.
    // "Every Friday" follows the day.
    function setBegin(begin) {
        const old = draft, end = new Date(old.end * 1000)
        const weekly = old.repeated === TimerBook.dayBit(new Date(old.begin * 1000))
        set({ begin: begin, end: remind ? begin : programme ? nextClock(begin, end.getHours(), end.getMinutes()) : begin + old.end - old.begin,
              repeated: weekly ? TimerBook.dayBit(new Date(begin * 1000)) : old.repeated })
    }
    function change(row, step) {
        const d = draft
        typed = ""
        switch (row) {
        case "kind":
            set({ kind: remind ? "record" : "remind" })
            if (d.kind === "remind")
                set({ end: d.begin + 3600 })
            break
        case "channel": {
            const at = channels.findIndex(c => c.ref === d.ref), next = channels[Math.max(0, Math.min(channels.length - 1, at + step))]
            if (next)
                set({ ref: next.ref, channel: next.name, picon: next.picon || "", kind: TimerBook.isIptv(next.ref) ? "record" : d.kind,
                      end: remind && TimerBook.isIptv(next.ref) ? d.begin + 3600 : d.end })
            focusRow = rows.findIndex(r => r.key === "channel")   // an IPTV channel has no "What it does" row above it
            break
        }
        case "day": {
            const begin = moveDays(d.begin, step)
            if (begin >= TimerBook.midnight(0) && begin < TimerBook.midnight(360))
                setBegin(begin)
            break
        }
        case "begin":
            // Never past the end, so one key press never makes it a day long
            if (remind || d.begin + step * 300 < d.end)
                set({ begin: d.begin + step * 300, end: remind ? d.begin + step * 300 : d.end })
            break
        case "end":
            if (d.end + step * 300 > d.begin && d.end + step * 300 <= d.begin + 86400)
                set({ end: d.end + step * 300 })
            break
        case "repeat": {
            const choices = [0, 127, 31, TimerBook.dayBit(new Date(d.begin * 1000))]
            if (timer && !choices.includes(timer.repeated))
                choices.push(timer.repeated)   // days picked in Enigma2's own screen
            set({ repeated: choices[(choices.indexOf(d.repeated) + step + choices.length) % choices.length] })
            break
        }
        case "wake":
            set({ wake: !d.wake })
        }
    }
    // A time from the number keys: 2, 1, 3, 0
    function type(row, digit) {
        if (row !== "begin" && row !== "end")
            return
        const text = (typedKey === row ? typed : "") + digit
        if (Number(text.slice(0, 1)) > 2 || Number(text.slice(0, 2)) > 23 || Number(text.slice(2, 3)) > 5)
            return
        typedKey = row
        typed = text
        if (text.length < 4)
            return
        typed = ""
        const hours = Number(text.slice(0, 2)), minutes = Number(text.slice(2))
        if (row === "end") {
            set({ end: nextClock(draft.begin, hours, minutes) })
        } else {
            const d = new Date(draft.begin * 1000)
            d.setHours(hours, minutes, 0, 0)
            setBegin(Math.floor(d.getTime() / 1000))
        }
    }

    function press(name) {
        switch (name) {
        case "save": save(); break
        case "stop": send("stop", { timer: key(timer) }); break
        case "delete":
            if (mode === "delete")
                send("delete", { timer: key(timer) })
            else {
                mode = "delete"   // asks first
                focusRow = -1
                button = "cancel"
            }
            break
        case "instead": giveUp(conflict[0]); break
        case "closeLive": send(asked.what, Object.assign({}, asked.fields, { closeLive: true })); break
        default: close()
        }
    }
    function giveUp(t) {
        if (t.state === "running" || t.state === "prepared")
            return
        turnOff = turnOff.concat([t])
        send(asked.what, asked.fields)
    }

    function handle(action) {
        if (!shown || ["power", "volumeUp", "volumeDown", "mute", "exportLogs"].includes(action) || action.startsWith("dev"))
            return false
        if (waiting)
            return true
        const row = focusRow >= 0 ? rows[focusRow] : null, forward = Language.rtl ? "left" : "right"
        if (action === "back") {
            if (typed !== "")
                typed = ""
            else
                close()
        } else if (action === "up" || action === "down") {
            typed = ""
            const last = rows.length - 1
            focusRow = action === "up" ? (focusRow < 0 ? last : Math.max(0, focusRow - 1)) : (focusRow < 0 || focusRow === last ? -1 : focusRow + 1)
        } else if (row && mode === "conflict") {
            if (action === "ok")
                giveUp(row)
        } else if (row && (action === "left" || action === "right")) {
            change(row.key, action === forward ? 1 : -1)
        } else if (row && row.key === "channel" && (action === "channelUp" || action === "channelDown")) {
            change(row.key, action === "channelDown" ? 10 : -10)
        } else if (row && action.startsWith("digit")) {
            type(row.key, action.slice(5))
        } else if (row && action === "ok") {
            typed = ""
            focusRow = -1   // on to the buttons
            button = buttons[0].key
        } else if (!row && (action === "left" || action === "right")) {
            const at = buttons.findIndex(b => b.key === button) + (action === forward ? 1 : -1)
            if (buttons[at])
                button = buttons[at].key
        } else if (!row && action === "ok") {
            press(button)
        }
        return true
    }

    // ---- Texts ----
    readonly property string titleText: mode === "message" ? messageTitle
        : mode === "connection" ? qsTr("Your account allows %n connection(s). Stop watching and record?", "", connections)
        : mode === "conflict" ? (connections > 0 ? qsTr("Not enough connections at that time") : qsTr("Not enough tuners at that time"))
        : mode === "delete" ? qsTr("Delete this timer?")
        : byHand ? qsTr("New timer") : (draft.name || draft.channel || "")
    readonly property string whenText: mode === "message" ? ""
        : ["conflict", "connection", "delete"].includes(mode) ? [TimerBook.dayText(draft.begin), TimerBook.timesText(draft), TimerBook.own(draft.name || draft.channel)].join("  ·  ")
        : programme ? TimerBook.dayText(programme.start) + "  ·  " + TimerBook.ltr(TimerBook.clock(programme.start) + " – " + TimerBook.clock(programme.end))
        : timer ? TimerBook.stateText(timer, Date.now() / 1000)
        : byHand ? "" : qsTr("No guide data for this channel: two hours from now")
    readonly property string infoText: {
        if (mode === "message")
            return messageText
        if (mode === "delete")
            return (running && !remind ? qsTr("The recording stops now. What was recorded so far is kept.") + " " : "")
                 + (draft.repeated ? qsTr("It repeats: all its coming days are deleted too.") : qsTr("Only this timer is deleted."))
        if (mode === "connection")
            return qsTr("Watching and recording count together. The channel you are watching is closed; satellite, cable and terrestrial channels can still be watched. Nothing has been saved yet.")
        if (mode === "conflict" && connections > 0) {
            const allows = qsTr("Your IPTV account allows %n connection(s) at the same time.", "", connections) + " "
            if (severalInTheWay)
                return allows + qsTr("Press OK on the one to turn off for this, or change nothing. Nothing has been saved or changed yet.")
            return allows + (buttons.length === 1 ? qsTr("The other one is recording now. Nothing has been saved or changed.")
                                                  : qsTr("That is not enough for both. Nothing has been saved or changed yet."))
        }
        if (mode === "conflict") {
            if (severalInTheWay)
                return qsTr("There is no free tuner. Press OK on the one to turn off for this, or change nothing. Nothing has been saved or changed yet.")
            return buttons.length === 1 ? qsTr("The other one is recording now, and there is no free tuner. Nothing has been saved or changed.")
                                        : qsTr("There is no free tuner for both. Nothing has been saved or changed yet.")
        }
        if (focusRow >= 0 && ["begin", "end"].includes((rows[focusRow] || {}).key))
            return qsTr("Left and Right change the time by 5 minutes, or type it with the number keys.")
        if (focusRow >= 0 && (rows[focusRow] || {}).key === "channel")
            return qsTr("Left and Right choose the channel, Ch+ and Ch− jump by ten. List: %1")
                .arg(TimerBook.own((channels.find(c => c.ref === draft.ref) || ({})).list || ""))
        if (remind)
            return running ? "" : qsTr("At %1 the TV switches to %2 by itself, whatever you are watching.").arg(TimerBook.ltr(TimerBook.clock(draft.begin))).arg(TimerBook.own(draft.channel))
        if (noDrive)
            return ""
        if (iptv) {
            const room = TimerBook.drive.state === "ok" ? qsTr("Space for recordings: %1.").arg(TimerBook.spaceText()) + " " : ""
            const allowed = (Backend.iptvRevision < 0 ? 0 : Backend.iptvAccount(Number(draft.ref.split(":")[1])).maxConnections) || 1
            return room + (allowed === 1
                ? qsTr("It needs the one connection of your IPTV account: no other channel of the account can be watched meanwhile.")
                : qsTr("It uses one of the %n connection(s) of your IPTV account.", "", allowed))
        }
        return TimerBook.drive.state === "ok"
             ? qsTr("Space for recordings: %1. If no tuner is free at that time, live TV switches to this channel.").arg(TimerBook.spaceText())
             : qsTr("If no tuner is free at that time, live TV switches to this channel.")
    }
    readonly property string warningText: {
        if (mode !== "edit" || remind)
            return ""
        const drive = TimerBook.drive
        const rest = draft.end - Math.max(draft.begin, Date.now() / 1000)   // what is still to come
        const length = running ? draft.end - draft.begin : rest             // what ends up in the file
        if (noDrive && soon)
            return qsTr("No drive is connected. A recording needs a USB stick or a hard disk. Connect one to the box and try again.")
        if (noDrive)
            return qsTr("No drive is connected. A recording needs a USB stick or a hard disk. You can save this timer now, but nothing is recorded unless a drive is connected before %1.").arg(TimerBook.ltr(TimerBook.clock(draft.begin)))
        if (drive.state !== "ok")
            return ""
        if (rest / 3600 * TimerBook.hourBytes > drive.free)
            return qsTr("This recording is longer (%1) than the space left. It stops when the drive is full.").arg(TimerBook.lengthText(rest))
        if (drive.fat && length > 3600)
            return qsTr("This drive (FAT) holds at most 4 GB per file, about 1 hour of HD. A longer recording may stop there.")
        return ""
    }

    // ---- The card ----
    Loader {
        anchors.fill: parent
        active: win.shown
        sourceComponent: Item {
            Rectangle {
                anchors.fill: parent
                color: Tokens.withAlpha(Tokens.background, 0.82)
            }
            Rectangle {
                anchors.centerIn: parent
                width: 1080
                height: body.implicitHeight + 2 * 48
                radius: Tokens.radiusL
                color: Tokens.surfaceSolid
                border.width: 1
                border.color: Tokens.withAlpha(Tokens.accentHi, 0.3)
                Column {
                    id: body
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.topMargin: 48
                    anchors.leftMargin: 56
                    anchors.rightMargin: 56
                    spacing: Tokens.spaceM

                    Item {
                        width: parent.width
                        height: 72
                        ChannelLogo {
                            id: logo
                            anchors.left: parent.left
                            width: 116
                            height: 72
                            name: win.draft.channel || ""
                            picon: win.picon
                        }
                        Text {
                            anchors.left: logo.right
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: kind.left
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            text: win.draft.channel || ""
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                        }
                        Row {
                            id: kind
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 12
                            TimerMark {
                                anchors.verticalCenter: parent.verticalCenter
                                remind: win.remind
                                size: 28
                            }
                            Text {
                                text: win.remind ? qsTr("Remind") : qsTr("Record")
                                color: win.remind ? Tokens.accentHi : Tokens.rec
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                                font.weight: Tokens.weightMedium
                            }
                        }
                    }
                    Column {
                        width: parent.width
                        spacing: 4
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            text: win.titleText
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textTitle - 4
                            font.weight: Tokens.weightSemibold
                        }
                        Text {
                            visible: text !== ""
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            text: win.whenText
                            color: Tokens.live
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                        }
                    }

                    // The rows to change
                    Column {
                        visible: win.mode === "edit" && win.rows.length > 0
                        width: parent.width
                        spacing: 10
                        Repeater {
                            model: win.mode === "edit" ? win.rows : []
                            delegate: Focusable {
                                id: row
                                required property var modelData
                                required property int index
                                width: body.width
                                height: 68
                                radius: Tokens.radiusM
                                focusScale: 1.01
                                focused: index === win.focusRow
                                Rectangle {
                                    anchors.fill: parent
                                    radius: Tokens.radiusM
                                    color: row.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.textPrimary, 0.05)
                                }
                                Text {
                                    id: label
                                    anchors.left: parent.left
                                    anchors.leftMargin: Tokens.spaceM
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: row.modelData.label
                                    color: Tokens.textPrimary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textLabel
                                }
                                Text {
                                    id: value
                                    anchors.right: parent.right
                                    anchors.rightMargin: Tokens.spaceM
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, row.width - label.width - 3 * Tokens.spaceM)
                                    elide: Text.ElideRight
                                    // The arrows point outwards in both directions of writing
                                    text: row.focused ? "‹  " + row.modelData.value + "  ›" : row.modelData.value
                                    color: row.focused ? Tokens.accentHi : Tokens.textPrimary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textLabel
                                    font.weight: Tokens.weightMedium
                                }
                                Text {
                                    anchors.right: value.left
                                    anchors.rightMargin: Tokens.spaceM
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: row.modelData.note
                                    color: Tokens.textSecondary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textBody
                                }
                            }
                        }
                    }
                    // The timers in the way
                    Repeater {
                        model: win.mode === "conflict" ? win.conflict.slice(0, 5) : []
                        delegate: Focusable {
                            id: other
                            required property var modelData
                            required property int index
                            readonly property bool busy: modelData.state === "running" || modelData.state === "prepared"
                            width: body.width
                            height: 96
                            radius: Tokens.radiusM
                            focusScale: 1.01
                            focused: win.severalInTheWay && index === win.focusRow
                            Rectangle {
                                anchors.fill: parent
                                radius: Tokens.radiusM
                                color: other.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.textPrimary, 0.05)
                            }
                            ChannelLogo {
                                id: otherLogo
                                anchors.left: parent.left
                                anchors.leftMargin: Tokens.spaceM
                                anchors.verticalCenter: parent.verticalCenter
                                width: 96
                                height: 60
                                name: other.modelData.channel
                                picon: Backend.iptvRevision < 0 ? "" : TimerBook.picon(other.modelData.ref)
                            }
                            Column {
                                anchors.left: otherLogo.right
                                anchors.leftMargin: Tokens.spaceM
                                anchors.right: chip.visible ? chip.left : parent.right
                                anchors.rightMargin: Tokens.spaceM
                                anchors.verticalCenter: parent.verticalCenter
                                Text {
                                    width: parent.width
                                    elide: Text.ElideRight
                                    horizontalAlignment: Text.AlignLeft
                                    text: TimerBook.name(other.modelData)
                                    color: Tokens.textPrimary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textLabel
                                }
                                Text {
                                    width: parent.width
                                    elide: Text.ElideRight
                                    horizontalAlignment: Text.AlignLeft
                                    text: TimerBook.whenText(other.modelData) + "  ·  " + TimerBook.own(other.modelData.channel)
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
                                strong: other.busy
                                text: other.busy ? qsTr("Recording") : other.focused ? qsTr("OK: turn off") : ""
                                tone: other.busy ? Tokens.rec : Tokens.accentHi
                            }
                        }
                    }

                    Text {
                        visible: text !== ""
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.WordWrap
                        text: win.infoText
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        lineHeight: 1.15
                    }
                    Rectangle {
                        visible: win.warningText !== ""
                        width: parent.width
                        height: warning.implicitHeight + 2 * Tokens.spaceM
                        radius: Tokens.radiusM
                        color: Tokens.withAlpha(Tokens.warn, 0.1)
                        border.width: 1
                        border.color: Tokens.withAlpha(Tokens.warn, 0.35)
                        Text {
                            id: warning
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.margins: Tokens.spaceL
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.WordWrap
                            text: win.warningText
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            lineHeight: 1.15
                        }
                    }
                    Item {
                        width: parent.width
                        height: actions.height
                        opacity: win.waiting ? 0.5 : 1
                        ButtonRow {
                            id: actions
                            anchors.left: parent.left
                            buttons: win.buttons
                            current: win.button
                            active: win.focusRow < 0
                        }
                    }
                }
            }
        }
    }

    TimerToast {
        id: toast
        visible: running && !win.shown
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY + 40
    }
}
