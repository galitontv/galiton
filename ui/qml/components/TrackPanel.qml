import QtQuick
import NoNameOS

// Audio & subtitles of the channel playing now: a side panel over the live picture.
// Opens with the Audio key or yellow (audio part) or the Subtitle key (subtitles part).
// Up/Down move, OK picks at once and the panel stays open so the change can be heard;
// Back, or the same key again, closes it. Subtitles are drawn by Enigma2 under our UI.
FocusScope {
    id: panel

    property bool shown: false
    signal closed()

    readonly property var tracks: Backend.tracks
    readonly property var audio: tracks.audio || []
    readonly property var subtitles: tracks.subtitles || []

    // Display name of a track: the language in its own language ("Deutsch"), else a number.
    function trackName(track, number) {
        const code = (track.language || "").toLowerCase()
        if (code === "qaa")
            return qsTr("Original language")
        if (code === "qad" || code === "nar")
            return qsTr("Audio description")
        const name = Backend.languageName(code)
        return name !== "" ? name : qsTr("Track %1").arg(number)
    }
    function subtitleKind(kind) {
        if (kind === "teletext")
            return qsTr("Teletext")
        if (kind === "dvb")
            return qsTr("Subtitles")
        return qsTr("Subtitle file")
    }

    // One list: section titles and notes cannot take focus, the rest are choices.
    readonly property var rows: {
        const list = [{ kind: "title", text: qsTr("Audio") }]
        if (!tracks.loaded)
            list.push({ kind: "note", text: qsTr("Loading…") })
        else if (!tracks.available)
            list.push({ kind: "note", text: qsTr("Not available for this channel.") })
        else if (audio.length === 0)
            list.push({ kind: "note", text: qsTr("No audio track information yet.") })
        for (let i = 0; i < audio.length; ++i)
            list.push({ kind: "audio", index: audio[i].index, active: audio[i].active,
                        label: trackName(audio[i], i + 1), detail: audio[i].description || "" })
        list.push({ kind: "title", text: qsTr("Subtitles") })
        if (tracks.loaded && tracks.available) {
            const anyOn = subtitles.some(s => s.active)
            list.push({ kind: "subtitle", index: -1, active: !anyOn, label: qsTr("Off"), detail: "" })
            if (subtitles.length === 0)
                list.push({ kind: "note", text: qsTr("This channel sends no subtitles.") })
            for (let j = 0; j < subtitles.length; ++j)
                list.push({ kind: "subtitle", index: subtitles[j].index, active: subtitles[j].active,
                            label: trackName(subtitles[j], j + 1), detail: subtitleKind(subtitles[j].kind) })
        }
        return list
    }
    function choosable(i) {
        return i >= 0 && i < rows.length && (rows[i].kind === "audio" || rows[i].kind === "subtitle")
    }
    // Focus on the active choice of a part ("audio" or "subtitle"), else its first choice.
    function focusPart(part) {
        let first = -1
        for (let i = 0; i < rows.length; ++i) {
            if (rows[i].kind !== part)
                continue
            if (first < 0)
                first = i
            if (rows[i].active) {
                show(i)
                return
            }
        }
        if (first >= 0)
            show(first)
        else
            move(1)
    }
    function show(i) {
        list.currentIndex = i
        list.positionViewAtIndex(i, ListView.Contain)
        const it = list.currentItem, m = Tokens.spaceXS   // room for the focus border
        if (it && it.y - list.contentY < m) list.contentY = Math.max(list.originY - list.topMargin, it.y - m)
        else if (it && it.y + it.height - list.contentY > list.height - m) list.contentY = it.y + it.height - list.height + m
    }
    property string wantedPart: "audio"
    function open(part) {
        wantedPart = part
        shown = true
        Backend.loadTracks()
        focusPart(part)
        forceActiveFocus()
    }
    function close() {
        shown = false
        focus = false   // or the screen's focus would come straight back to the hidden panel
        closed()
    }
    function move(step) {
        let i = list.currentIndex
        do {
            i += step
        } while (i >= 0 && i < rows.length && !choosable(i))
        if (choosable(i))
            show(i)
    }
    // The list is built again when the answer arrives: keep focus on the same part.
    onRowsChanged: if (shown && !choosable(list.currentIndex)) focusPart(wantedPart)

    // Tracks of a stream can appear a moment after it starts: ask again while the panel shows.
    Timer {
        interval: 2000
        repeat: true
        running: panel.shown && (!panel.tracks.loaded || (panel.tracks.available && panel.audio.length === 0))
        onTriggered: Backend.loadTracks()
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
            text: qsTr("Audio & subtitles")
            elide: Text.ElideRight
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSubtitle
            font.weight: Tokens.weightSemibold
        }

        ListView {
            id: list
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: heading.bottom
            anchors.bottom: hints.top
            anchors.topMargin: Tokens.spaceS
            anchors.bottomMargin: Tokens.spaceM
            anchors.leftMargin: Tokens.spaceM
            anchors.rightMargin: Tokens.spaceM
            topMargin: Tokens.spaceXS
            bottomMargin: Tokens.spaceXS
            clip: true
            interactive: false
            keyNavigationEnabled: false
            focus: true
            model: panel.rows
            highlightMoveDuration: 0
            // All rows exist at once (a few dozen at most), so scrolling to one is always exact
            cacheBuffer: 10000

            delegate: Item {
                id: row
                required property var modelData
                required property int index
                readonly property bool choice: modelData.kind === "audio" || modelData.kind === "subtitle"
                readonly property bool focused: choice && ListView.isCurrentItem && panel.shown
                width: ListView.view.width
                height: modelData.kind === "title" ? 64 : modelData.kind === "note" ? 56 : 88

                Text {
                    visible: row.modelData.kind === "title" || row.modelData.kind === "note"
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: Tokens.spaceS
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: row.modelData.kind === "title" ? Tokens.spaceXS : Tokens.spaceS
                    horizontalAlignment: Text.AlignLeft
                    text: row.modelData.text || ""
                    elide: Text.ElideRight
                    color: row.modelData.kind === "title" ? Tokens.accentHi : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    font.weight: row.modelData.kind === "title" ? Tokens.weightMedium : Tokens.weightRegular
                }

                Focusable {
                    visible: row.choice
                    anchors.fill: parent
                    anchors.topMargin: Tokens.spaceXS / 2
                    anchors.bottomMargin: Tokens.spaceXS / 2
                    // Inset on both sides so the 2% growth and the focus ring are not clipped by the list
                    anchors.leftMargin: Tokens.spaceS
                    anchors.rightMargin: Tokens.spaceS
                    radius: Tokens.radiusM
                    focusScale: 1.02
                    focused: row.focused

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
                        border.color: row.modelData.active ? Tokens.accentHi : Tokens.textSecondary
                        Rectangle {
                            anchors.centerIn: parent
                            width: 14
                            height: 14
                            radius: 7
                            visible: row.modelData.active === true
                            color: Tokens.accentHi
                        }
                    }
                    Column {
                        anchors.left: mark.right
                        anchors.leftMargin: Tokens.spaceM
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            text: row.modelData.label || ""
                            elide: Text.ElideRight
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                            font.weight: row.modelData.active ? Tokens.weightSemibold : Tokens.weightRegular
                        }
                        Text {
                            width: parent.width
                            visible: text !== ""
                            horizontalAlignment: Text.AlignLeft
                            text: row.modelData.detail || ""
                            elide: Text.ElideRight
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                    }
                }
            }
        }

        // Fades out rows cut by the bottom edge, so a half row reads as "more below"
        Rectangle {
            anchors.left: list.left
            anchors.right: list.right
            anchors.bottom: list.bottom
            height: 72
            visible: list.contentY + list.height < list.contentHeight - 1
            gradient: Gradient {
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 1.0; color: Tokens.surface }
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
            move(-1)
        } else if (action === "down") {
            move(1)
        } else if (action === "ok" && choosable(list.currentIndex)) {
            const r = rows[list.currentIndex]
            if (r.kind === "audio")
                Backend.setAudioTrack(r.index)
            else
                Backend.setSubtitle(r.index)
        } else if (action === "subtitle") {
            if (wantedPart === "subtitle") close()
            else { wantedPart = "subtitle"; focusPart("subtitle") }
        } else if (action === "audio" || action === "yellow") {
            if (wantedPart === "audio") close()
            else { wantedPart = "audio"; focusPart("audio") }
        } else if (action === "back" || action === "left" || action === "right") {
            if (action === "back") close()
        } else if (action.startsWith("digit") || action === "channelUp" || action === "channelDown"
                   || action === "volumeUp" || action === "volumeDown" || action === "mute") {
            return   // let Watch zap (the panel closes when the channel changes)
        }
        event.accepted = true
    }
}
