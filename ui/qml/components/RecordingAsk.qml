import QtQuick
import NoNameOS

// A question about recordings that takes the remote until it is answered (DECISIONS "Recording IPTV channels" and
// "Before a recording takes the TV"; docs/mockups/iptv-recording-*.png). Main keeps one over every screen:
//  - an IPTV channel cannot be watched because recordings use the account's connections: stop one, or not
//  - a recording is about to change the channel or to close the IPTV stream: over the bright picture, and gone by
//    itself when the recording begins (no answer: the recording wins). A second one waits for its turn
// The box decides and does everything; this only asks it. Power and volume still work.
FocusScope {
    id: layer

    property var question: null     // { title, items: [{ timer, name, line, runs }], info, buttons: [{ key, label }], over }
    property var channel: ({})      // the IPTV channel that was refused, played once a recording is stopped
    property var timer: null        // the recording that is coming
    property var later: []          // more of them: { warning, ends }
    property var sent: []           // what the box has not answered yet: { what: "stop" or "skip", timer, play, at }
    readonly property bool active: question !== null && !Backend.standby && Backend.handoverScreen === ""
    readonly property bool over: question !== null && question.over
    readonly property var items: question ? question.items : []

    signal say(string text)         // a short line for Main

    visible: active

    function ask(what, start) {
        question = what
        actions.current = start
    }
    // One that waits for its connection (another device has it) does not record yet: it is cancelled, not stopped
    function runs(t) { return t.state === "running" }
    function line(t) { return (runs(t) ? qsTr("Recording until %1") : qsTr("Waiting to record, until %1")).arg(TimerBook.ltr(TimerBook.clock(t.end)))
        + (t.channel && t.channel !== t.name ? "  ·  " + TimerBook.own(t.channel) : "") }
    function refuse(refusal, wanted) {
        const busy = Array.from(refusal.recordings || [])
        channel = wanted
        if (busy.length === 0)
            return
        ask({ title: wanted.name ? qsTr("%1 cannot be watched now").arg(TimerBook.own(wanted.name)) : qsTr("The IPTV channel cannot be watched now"),
              items: busy.map((t, i) => ({ timer: t, name: (busy.length > 1 ? (i + 1) + ".  " : "") + TimerBook.own(TimerBook.name(t)), line: line(t), runs: runs(t) })),
              info: qsTr("Your account allows %n connection(s), and none is free now.", "", refusal.connections || 1)
                    + (busy.some(runs) ? " " + qsTr("What was recorded so far is kept when you stop.") : ""),
              buttons: busy.map((t, i) => ({ key: "stop" + i, label: busy.length > 1 ? (runs(t) ? qsTr("Stop no. %1") : qsTr("Cancel no. %1")).arg(i + 1)
                                                                            : runs(t) ? qsTr("Stop recording") : qsTr("Cancel the recording") }))
                           .concat([{ key: "cancel", label: busy.every(runs) ? qsTr("Cancel") : qsTr("Back") }]),
              over: false }, "cancel")   // OK pressed twice by mistake never stops a recording
    }
    function warn(warning) {
        if (over) {
            later = later.concat([{ warning: warning, ends: Date.now() + warning.seconds * 1000 }])
            return
        }
        const t = warning.timer
        const name = TimerBook.name(t)
        const what = name === t.channel ? qsTr("Recording of %1 starts in 1 minute.").arg(TimerBook.own(name))   // added by hand
                                        : qsTr("Recording of %1 on %2 starts in 1 minute.").arg(TimerBook.own(name)).arg(TimerBook.own(t.channel))
        timer = t
        ask({ title: what + " " + (warning.changes === "stream" ? qsTr("The IPTV channel you are watching will be closed.") : qsTr("The TV will switch.")),
              items: [],
              info: (warning.changes === "stream" ? qsTr("Your IPTV account has no connection left for both.") : qsTr("No tuner is free for both."))
                    + (t.repeated ? " " + qsTr("The recording repeats: cancelling is for this time only.") : ""),
              buttons: [{ key: "ok", label: qsTr("OK") }, { key: "skip", label: qsTr("Cancel the recording") }], over: true }, "ok")
        gone.interval = Math.max(5, warning.seconds) * 1000
        gone.restart()
    }
    function close() {
        question = null
        gone.stop()
        const waiting = later.filter(l => l.ends - Date.now() > 5000)
        later = waiting.slice(1)
        if (waiting.length > 0)
            warn(Object.assign({}, waiting[0].warning, { seconds: Math.round((waiting[0].ends - Date.now()) / 1000) }))
    }
    function press(key) {
        const stops = key.startsWith("stop") ? items[Number(key.slice(4))].timer : null
        const coming = timer
        close()
        if (stops)
            send(runs(stops) ? "stop" : "skip", stops, true)
        else if (key === "skip")
            send("skip", coming, false)
    }
    function send(what, t, play) {
        sent = sent.concat([{ what: what, timer: t, play: play, at: Date.now() }])
        if (!Backend.timerRequest(what, { timer: { id: t.id, ref: t.ref, begin: t.begin } })) {
            sent = []
            layer.say(qsTr("The box did not answer. Check the connection and try again."))
        }
    }
    Timer {
        id: gone
        onTriggered: if (layer.over) layer.close()
    }
    Connections {
        target: Backend
        function onIptvRefused(refusal, channel) { layer.refuse(refusal, channel) }
        function onRecordingSoon(warning) { layer.warn(warning) }
        function onIptvPlayingChanged() {
            if (!layer.over || Backend.iptvPlaying.why !== "recording")
                return
            layer.later = layer.later.filter(l => l.warning.changes !== "stream")   // it has begun: that stream is closed
            layer.close()
        }
        function onTvSwitched() { if (layer.over) layer.close() }
        function onTimerDone(what, ok, answer) {
            const mine = layer.sent.find(s => s.what === what && Date.now() - s.at < 20000)
            layer.sent = layer.sent.filter(s => s !== mine)
            if (!mine)
                return
            // "not running": it has just ended by itself, which leaves the connection free too
            if (mine.play && (ok || what === "stop" && answer.error === "not running") && layer.channel.key)
                Backend.iptvPlay(layer.channel)
            if (what === "stop") {
                if (!ok && answer.error !== "not running")
                    layer.say(qsTr("The recording could not be stopped. Look at it in Timers."))
            } else {
                layer.say(ok ? (mine.timer.repeated ? qsTr("Cancelled for this time: %1") : qsTr("Cancelled: %1")).arg(TimerBook.own(TimerBook.name(mine.timer)))
                             : answer.error === "running" ? qsTr("It is recording already. You can stop it in Timers.")
                             : qsTr("The recording could not be cancelled. Look at it in Timers."))
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: !layer.over
        color: Tokens.withAlpha(Tokens.background, 0.82)
    }
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: layer.over ? Tokens.safeY : (parent.height - height) / 2
        width: 1160
        height: body.implicitHeight + 2 * 44
        radius: Tokens.radiusL
        color: Tokens.surfaceSolid
        border.width: layer.over ? 2 : 1
        border.color: layer.over ? Tokens.warn : Tokens.withAlpha(Tokens.accentHi, 0.3)
        Column {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: 44
            anchors.leftMargin: 56
            anchors.rightMargin: 56
            spacing: Tokens.spaceM

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                maximumLineCount: 5
                elide: Text.ElideRight
                text: layer.question ? layer.question.title : ""
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: layer.over ? Tokens.textSubtitle + 4 : Tokens.textTitle - 4
                font.weight: Tokens.weightSemibold
            }
            Repeater {
                model: layer.items
                delegate: Item {
                    id: row
                    required property var modelData
                    width: body.width
                    height: 80
                    ChannelLogo {
                        id: logo
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 128
                        height: 80
                        name: row.modelData.timer.channel || "TV"
                        picon: Backend.revision < 0 || Backend.iptvRevision < 0 ? "" : TimerBook.picon(row.modelData.timer.ref)
                    }
                    Column {
                        anchors.left: logo.right
                        anchors.leftMargin: Tokens.spaceM
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            text: row.modelData.name
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                            font.weight: Tokens.weightMedium
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            text: row.modelData.line
                            color: row.modelData.runs ? Tokens.rec : Tokens.warn
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                }
            }
            Text {
                visible: text !== ""
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                lineHeight: 1.2
                text: layer.question ? layer.question.info : ""
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
            ButtonRow {
                id: actions
                anchors.left: parent.left
                active: layer.activeFocus
                buttons: layer.question ? layer.question.buttons : []
                onPressed: (key) => layer.press(key)
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "volumeUp" || action === "volumeDown")
            Backend.changeVolume(action === "volumeUp" ? 1 : -1)
        else if (action === "mute")
            Backend.toggleMute()
        else if (action === "power")
            Backend.setStandby(true)
        else if (action === "back")
            layer.press(layer.over ? "ok" : "cancel")
        else
            actions.handle(action)
        event.accepted = true   // nothing else while it asks
    }
}
