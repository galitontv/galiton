import QtQuick
import NoNameOS

// Player of the IPTV channel playing now (bridge 0.66): a side panel over the live picture, opened with
// Green. Top: what plays (picture, player, sound, how long), then the player picked for this channel (the only
// part with focus; OK picks and the channel opens again with it at once), then what happened on this channel
// (bridge 0.69, kept by the box in memory only). What the box does not know is left out.
// The general setting is in Settings > Channels & tuner > IPTV playback. Back or Green again closes it.
FocusScope {
    id: panel
    objectName: "playerPanel"

    property bool shown: false
    signal closed()
    // A pick sent and not answered yet: more OK presses wait (Codex audit 18 Dec); notSaved: the box answered
    // that it could not write the pick (flash full)
    property bool asking: false
    property bool notSaved: false
    Connections {
        target: Backend
        function onIptvDone(kind, ok, error) {
            if (kind !== "player" || !panel.asking)
                return
            panel.asking = false
            panel.notSaved = !ok && String(error).indexOf("could not be saved") >= 0
        }
    }

    readonly property var status: Backend.iptvPlayer
    readonly property var playing: Backend.iptvPlaying
    readonly property var channel: status.channel && playing.key !== undefined && status.channel.key === playing.key
                                   && status.channel.account === playing.account ? status.channel : null

    function playerName(player) {
        return player === "exte" ? "exteplayer3" : "GStreamer"
    }
    function modeName(mode) {
        return mode === "gst" ? "GStreamer" : mode === "exte" ? "exteplayer3" : qsTr("Automatic")
    }

    function ltr(text) { return "\u2066" + text + "\u2069" }   // stays left to right in Arabic

    // Starting / Reconnecting…: no picture yet, and the numbers would still be the last channel's
    readonly property bool waiting: !!playing.phase
    readonly property var video: channel && !waiting && Backend.epgRevision >= 0 ? (Backend.playingVideo() || ({})) : ({})
    readonly property string pictureSize: Number(video.width) > 0 && Number(video.height) > 0
                                          ? video.width + " × " + video.height : ""
    // Just started, not everything known yet: the lines stay, so the choices do not jump (exteplayer3 needs over 10 s)
    readonly property bool settling: !!channel && !waiting && Number(channel.seconds) < 20
    readonly property var badges: {
        if (pictureSize === "")
            return []
        const w = Number(video.width), h = Number(video.height)
        const list = [w >= 3800 || h >= 2100 ? "UHD" : w >= 1900 || h >= 1000 ? "FHD" : w >= 1200 || h >= 700 ? "HD" : "SD"]
        if (Number(video.fps) > 0)
            list.push(video.fps + " fps")
        if (video.wide !== undefined && video.wide !== null)
            list.push(video.wide ? "16:9" : "4:3")
        return list
    }
    onPictureSizeChanged: if (shown && pictureSize !== "") Backend.loadTracks()   // tracks come after the start

    // "FR · DD+ · 2 tracks": the parts the box knows
    readonly property string soundText: {
        const tracks = channel && !waiting && Backend.tracks.available ? (Backend.tracks.audio || []) : []
        if (!tracks.length)
            return ""
        const track = tracks.find(a => a.active) || tracks[0]
        const code = String(track.language || "").toLowerCase()
        const short = { fra: "FR", fre: "FR", eng: "EN", deu: "DE", ger: "DE", ara: "AR", spa: "ES", ita: "IT",
                        por: "PT", nld: "NL", dut: "NL", tur: "TR", rus: "RU", pol: "PL", qaa: "VO", qad: "AD", und: "", mis: "" }
        const text = (track.description || "") + " " + (track.codec || "")
        const format = /ac-?3\+|e-?ac-?3|dd\+/i.test(text) ? "DD+" : /ac-?3|dolby|\bdd\b/i.test(text) ? "DD"
                     : /aac/i.test(text) ? "AAC" : /mpeg|mp2|mp3/i.test(text) ? "MPEG" : ""
        const parts = [code in short ? short[code] : code.slice(0, 3).toUpperCase(), format].filter(s => s !== "").map(ltr)
        if (tracks.length > 1)
            parts.push(qsTr("%n track(s)", "", tracks.length))
        return parts.join(" · ")
    }
    readonly property string playedText: {
        if (!channel || waiting || channel.seconds === undefined || channel.seconds === null)
            return ""
        const minutes = Math.floor(channel.seconds / 60)
        return minutes < 1 ? qsTr("Less than a minute") : minutes < 60 ? qsTr("%1 min").arg(minutes)
             : qsTr("%1 h %2 min").arg(Math.floor(minutes / 60)).arg(minutes % 60)
    }
    readonly property var facts: !channel ? [] : [
        { label: qsTr("Player"), text: channel.switched ? qsTr("%1 · chosen automatically").arg(ltr(playerName(channel.player)))
                                                        : playerName(channel.player) },
        { label: qsTr("Sound"), text: soundText },
        { label: qsTr("Playing for"), text: playedText }
    ].filter(f => f.text !== "" || waiting || settling)   // while waiting the rows stay, so the choices do not jump

    readonly property var choices: !channel || !status.exteplayer3 ? [] : [
        { value: "", label: qsTr("Use the general setting"), detail: modeName(status.mode) },
        { value: "gst", label: "GStreamer", detail: qsTr("Plays the most kinds of stream") },
        { value: "exte", label: "exteplayer3", detail: qsTr("Lighter; try it when a channel does not play well") }
    ]
    readonly property string note: !status.mode ? qsTr("Loading…")
        : !channel ? qsTr("No internet channel is playing.")
        : !status.exteplayer3 ? qsTr("Only GStreamer is installed on this box.")
        : notSaved ? qsTr("Could not be saved: the box's storage may be full.")
        : !channel.choice ? ""   // the line stays empty, so nothing below moves
        : status.remember ? qsTr("Kept for this channel.")
                          : qsTr("Only while you watch it: remembering is off in Settings.")

    readonly property var history: channel && channel.events ? channel.events : []
    function eventText(e) {
        const player = ltr(playerName(e.player))
        return e.what === "started" ? qsTr("Started with %1").arg(player)
             : e.what === "opened" ? qsTr("Opened with %1").arg(player)
             : e.what === "failed" ? qsTr("%1 could not play it").arg(player)
             : e.what === "stopped" ? qsTr("The stream stopped")
             : e.what === "reconnected" ? qsTr("Reconnected")
             : e.what === "lost" ? qsTr("Could not reconnect") : ""
    }

    property int current: 0   // the choice with focus
    function focusChoice() {
        current = Math.max(0, choices.findIndex(c => c.value === (channel ? channel.choice || "" : "")))
    }
    onChannelChanged: if (shown && !known) { known = !!channel; focusChoice() }   // the first answer
    property bool known: false
    property string openedKey: ""   // the channel it was opened on (Watch closes it when another one plays)
    function open() {
        shown = true
        notSaved = false
        known = !!channel
        openedKey = playing.key || ""
        Backend.loadIptvPlayer()
        Backend.loadPlayingVideo()
        Backend.loadTracks()
        focusChoice()
        forceActiveFocus()
    }
    function close() {
        shown = false
        focus = false   // or the screen's focus would come straight back to the hidden panel
        closed()
    }
    // The player, the picture and the history can change while the panel shows: asked again
    Timer {
        interval: 3000
        repeat: true
        running: panel.shown
        onTriggered: {
            Backend.loadIptvPlayer()
            Backend.loadPlayingVideo()
            if (panel.channel && !panel.waiting && panel.soundText === "")
                Backend.loadTracks()   // known a little after the start
        }
    }

    visible: opacity > 0
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Tokens.motionFast } }

    // Shade on the panel's side, so it reads over a bright picture
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: Language.rtl ? 1.0 : 0.0; color: "transparent" }
            GradientStop { position: Language.rtl ? 0.0 : 1.0; color: Tokens.background }
        }
        opacity: 0.7
    }

    Rectangle {
        id: sheet
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        anchors.topMargin: Tokens.safeY
        anchors.bottomMargin: Tokens.safeY
        anchors.rightMargin: panel.shown ? Tokens.safeX : Tokens.safeX - Tokens.spaceXL
        Behavior on anchors.rightMargin { NumberAnimation { duration: Tokens.motionFast; easing.type: Easing.OutCubic } }
        width: 720
        radius: Tokens.radiusL
        color: Tokens.surface
        border.color: Tokens.line
        border.width: 1

        Text {
            id: heading
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Tokens.spaceL
            horizontalAlignment: Text.AlignLeft
            text: qsTr("Player")
            elide: Text.ElideRight
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSubtitle
            font.weight: Tokens.weightSemibold
        }

        component Line: Text {
            horizontalAlignment: Text.AlignLeft
            elide: Text.ElideRight
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
        }
        component Title: Line {
            color: Tokens.accentHi
            font.weight: Tokens.weightMedium
        }

        Column {
            id: body
            objectName: "playerPanelBody"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: heading.bottom
            anchors.topMargin: Tokens.spaceS
            anchors.leftMargin: Tokens.spaceL
            anchors.rightMargin: Tokens.spaceL
            // Fits above the key hints? (checked by the tour)
            readonly property real space: hints.y - y - Tokens.spaceXS

            Title { width: parent.width; text: qsTr("Playing now"); visible: !!panel.channel }
            Row {
                visible: !!panel.channel && (panel.waiting || panel.settling || panel.pictureSize !== "")
                width: body.width
                height: 56
                spacing: Tokens.spaceS
                Line {
                    anchors.verticalCenter: parent.verticalCenter
                    text: panel.playing.phase === "reconnecting" ? qsTr("Reconnecting…")
                        : panel.pictureSize === "" ? qsTr("Starting…") : panel.ltr(panel.pictureSize)
                    font.pixelSize: Tokens.textLogo
                    font.weight: Tokens.weightSemibold
                }
                Repeater {
                    model: panel.badges
                    delegate: Rectangle {
                        required property string modelData
                        anchors.verticalCenter: parent.verticalCenter
                        width: badge.implicitWidth + 2 * Tokens.spaceS
                        height: 38
                        radius: Tokens.radiusS
                        color: Tokens.surface2
                        Line { id: badge; anchors.centerIn: parent; text: panel.ltr(parent.modelData); font.pixelSize: Tokens.textSmall; font.weight: Tokens.weightMedium }
                    }
                }
            }
            Repeater {
                model: panel.facts
                delegate: Row {
                    id: fact
                    required property var modelData
                    width: body.width
                    height: 38
                    Line { width: 190; anchors.verticalCenter: parent.verticalCenter; text: fact.modelData.label; color: Tokens.textSecondary }
                    Line { width: fact.width - 190; anchors.verticalCenter: parent.verticalCenter; text: fact.modelData.text || "–" }
                }
            }

            Item { width: 1; height: Tokens.spaceM; visible: !!panel.channel }
            Title { width: parent.width; text: qsTr("Player for this channel"); visible: !!panel.channel }
            Item { width: 1; height: Tokens.spaceS; visible: panel.choices.length > 0 }
            Repeater {
                model: panel.choices.length   // a number: the rows stay the same while the box's answers come in
                // Room between the rows, so the focused one (lifted and larger) covers no text
                delegate: Item {
                    id: slot
                    required property int index
                    width: body.width
                    height: 90
                Focusable {
                    id: row
                    readonly property int index: slot.index
                    readonly property var choice: panel.choices[index] || ({})
                    readonly property bool active: !!panel.channel && (panel.channel.choice || "") === choice.value
                    anchors.centerIn: parent
                    width: parent.width
                    height: 78
                    radius: Tokens.radiusM
                    focusScale: 1.02
                    focused: panel.shown && panel.current === index

                    Rectangle {
                        anchors.fill: parent
                        radius: Tokens.radiusM
                        color: row.focused ? Tokens.surface2 : "transparent"
                    }
                    // Chosen mark: a filled dot, an empty ring for the others (drawn, no font glyph needed)
                    Rectangle {
                        id: mark
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        width: 28
                        height: 28
                        radius: 14
                        color: "transparent"
                        border.width: 3
                        border.color: row.active ? Tokens.accentHi : Tokens.textSecondary
                        Rectangle {
                            anchors.centerIn: parent
                            width: 14
                            height: 14
                            radius: 7
                            visible: row.active
                            color: Tokens.accentHi
                        }
                    }
                    Column {
                        anchors.left: mark.right
                        anchors.leftMargin: Tokens.spaceM
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        Line { width: parent.width; text: row.choice.label || ""; font.pixelSize: Tokens.textLabel
                               font.weight: row.active ? Tokens.weightSemibold : Tokens.weightRegular }
                        Line { width: parent.width; text: row.choice.detail || ""; color: Tokens.textSecondary; font.pixelSize: Tokens.textSmall }
                    }
                }
                }
            }
            Item { width: 1; height: Tokens.spaceXS }
            Line {
                width: parent.width
                text: panel.note
                color: Tokens.textSecondary
                font.pixelSize: Tokens.textSmall
                wrapMode: Text.WordWrap
                maximumLineCount: 2
            }

            Item { width: 1; height: Tokens.spaceM; visible: panel.history.length > 0 }
            Title { width: parent.width; text: qsTr("On this channel"); visible: panel.history.length > 0 }
            Repeater {
                model: panel.history
                delegate: Row {
                    id: event
                    required property var modelData
                    readonly property bool bad: ["failed", "stopped", "lost"].indexOf(modelData.what) >= 0
                    width: body.width
                    height: 36
                    spacing: Tokens.spaceS
                    Rectangle { width: 12; height: 12; radius: 6; anchors.verticalCenter: parent.verticalCenter; color: event.bad ? Tokens.warn : Tokens.ok }
                    Line { id: clock; anchors.verticalCenter: parent.verticalCenter; color: Tokens.textSecondary
                           text: panel.ltr(Qt.formatTime(new Date(event.modelData.at * 1000), "hh:mm")) }
                    Line { width: event.width - clock.width - 12 - 2 * Tokens.spaceS; anchors.verticalCenter: parent.verticalCenter; text: panel.eventText(event.modelData) }
                }
            }
        }

        // Key hints as key + label pairs (a Row keeps each pair together in Arabic)
        Row {
            id: hints
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.margins: Tokens.spaceL
            spacing: Tokens.spaceL
            Repeater {
                model: [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Close")]]
                delegate: Row {
                    required property var modelData
                    spacing: Tokens.spaceS
                    Text {
                        text: parent.modelData[0]
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                    Text {
                        text: parent.modelData[1]
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                }
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "up") {
            current = Math.max(0, current - 1)
        } else if (action === "down") {
            current = Math.min(Math.max(0, choices.length - 1), current + 1)
        } else if (action === "ok" && choices[current] && channel && !asking) {
            const value = choices[current].value
            if (value !== (channel.choice || "")) {
                if (Backend.setIptvChannelPlayer(channel.account, channel.key, value))
                    asking = true
                else
                    console.warn("Player panel: the box is not connected")
            }
        } else if (action === "green" || action === "back") {
            close()
        } else if (action === "left" || action === "right") {
            // nothing to the sides
        } else if (action.startsWith("digit") || action === "channelUp" || action === "channelDown"
                   || action === "volumeUp" || action === "volumeDown" || action === "mute") {
            return   // let Watch zap (the panel closes when the channel changes)
        }
        event.accepted = true
    }
}
