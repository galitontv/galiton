import QtQuick
import QtQuick.Effects
import NoNameOS

// Cinematic: a store style package (ui/styles/README.md, contract 1; DECISIONS "Store infobar banners and details
// page": it left the image on 4 Dec). Presentation only: it reads only "infobar" (never Backend); the data, the
// signal poll, the picture size and the tracks (manifest "needs") belong to the Infobar.
// Cinematic bottom scrim and card (refined 3 Dec, mockup https://claude.ai/artifact/Cw6kvfvwcXivsmJeoPBmAm):
// one fixed height in every state (guide or not, IPTV or tuner, Arabic), rows that keep their place when
// empty, programme only in the middle, source line with the technical details on the right.
Item {
    id: card
    objectName: "cinematicInfobar"
    required property var infobar
    readonly property bool iptv: infobar.iptv
    readonly property var channel: infobar.channel
    readonly property var programme: infobar.programme
    readonly property var nextProgramme: infobar.nextOnes.length > 0 ? infobar.nextOnes[0] : ({})
    readonly property var info: infobar.info
    readonly property var tuner: infobar.tuner
    // Picture size and shape (IPTV: of the stream Enigma2 plays, asked by Infobar only while shown and playing).
    readonly property var video: infobar.video
    readonly property real now: infobar.now
    function numeric(value) { return infobar.valid(value) && Number.isFinite(Number(value)) }
    function ltr(value) { return infobar.ltr(value) }
    function fade(color, alpha) { return infobar.fade(color, alpha) }
    function time(value) { return ltr(infobar.time(value)) }
    // Arabic day and month names, but the same 0-9 digits as the times.
    function latinDigits(text) { return String(text).replace(/[٠-٩]/g, d => String(d.charCodeAt(0) - 0x0660)) }
    readonly property var quality: numeric(info.snrPercent) ? info.snrPercent : tuner.quality
    readonly property var snrDb: numeric(info.snrDb) ? info.snrDb : tuner.snrDb
    readonly property bool hasSnr: !iptv && (numeric(quality) || numeric(snrDb))
    readonly property bool hasStrength: !iptv && numeric(info.strength)
    readonly property int receptionCount: Number(hasSnr) + Number(hasStrength)
    readonly property string accountName: iptv ? (infobar.iptvChannel.accountName || "") : ""
    readonly property string sourceText: iptv ? qsTr("IPTV") + (accountName ? " · " + accountName : "")
                                              : infobar.tunerDetail() || info.source || ""
    readonly property bool satellite: infobar.valid(tuner.orbpos)
    readonly property string sourceIcon: iptv ? "globe" : satellite ? "dish" : "aerial"
    // "playing", "stopped", and from UI r178 (bridge 0.67) "starting" / "reconnecting" until the picture is there
    readonly property string streamState: infobar.streamState
    readonly property var pictureBadges: {
        const result = []
        const h = Number(video.height || 0)
        if (h >= 2160) result.push("UHD")
        else if (h >= 720) result.push("HD")
        else if (h > 0) result.push("SD")
        else if (channel.hd === true) result.push("HD")
        if (video.wide !== undefined && video.wide !== null) result.push(ltr(video.wide ? "16:9" : "4:3"))
        return result
    }
    readonly property string resolutionText: Number(video.width) > 0 && Number(video.height) > 0
                                             ? ltr(video.width + " × " + video.height) : ""
    // Subtitles and Dolby of the channel playing now (Infobar asks once per channel; nothing when hidden).
    readonly property var subtitleTracks: infobar.subtitleTracks || []
    // Feature badges are always shown; the ones the channel does not have are dimmed.
    // IPTV has no CRYPT/TXT/HBBTV (broadcast only); its picture badges move here, as the state chip takes row 1.
    readonly property bool hasDolby: infobar.hasDolby === true
    readonly property var featureBadges: iptv
        ? pictureBadges.map(b => ({ text: b, on: true, accent: true })).concat([
            { text: qsTr("DOLBY"), on: hasDolby },
            { text: qsTr("SUB"), on: subtitleTracks.length > 0 }])
        : [
        { text: qsTr("CRYPT"), on: channel.encrypted === true },
        { text: qsTr("DOLBY"), on: hasDolby },
        { text: qsTr("TXT"), on: info.txt === true || subtitleTracks.some(t => t.kind === "teletext") },
        { text: qsTr("SUB"), on: subtitleTracks.length > 0 },
        { text: qsTr("HBBTV"), on: info.hbbtv === true }
    ]
    readonly property bool timedProgramme: numeric(programme.start) && numeric(programme.end) && programme.end > programme.start
    readonly property bool hasNext: !!nextProgramme.title

    // One height for every state, so nothing moves when zapping.
    readonly property int rowLine: 34          // small text rows
    readonly property int titleLine: 46        // programme title row
    // Picon mirror (values tuned in ui/tools/mirror-lab.qml)
    readonly property int piconHeight: 104
    readonly property int mirrorHeight: 48     // px under the picon
    readonly property real mirrorStrength: 0.5 // right under the picon
    readonly property real mirrorHalfAt: 0.45  // where it is half gone (0..1)
    readonly property real mirrorSqueeze: 1.0  // 1 = true mirror
    readonly property int mirrorGap: 8
    // tall enough for name row + picon + mirror; one fixed height in every state
    readonly property int contentHeight: rowLine + 6 + piconHeight + mirrorGap + mirrorHeight
    implicitHeight: contentHeight + 2 * Tokens.spaceS

    component Chip: Rectangle {
        property alias text: chipText.text
        property color tone: card.fade(Tokens.textPrimary, 0.16)
        property color ink: Tokens.textPrimary
        width: chipText.implicitWidth + 2 * Tokens.spaceS * 0.75
        height: 32
        radius: Tokens.radiusS * 0.85
        color: tone
        LineText { id: chipText; anchors.centerIn: parent; color: parent.ink; font.weight: Tokens.weightSemibold }
    }
    component LineText: Text {
        textFormat: Text.PlainText
        horizontalAlignment: Text.AlignLeft
        verticalAlignment: Text.AlignVCenter
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSmall
    }
    component Divider: Rectangle {
        width: 1
        color: card.fade(Tokens.textPrimary, 0.16)
    }

    // Extend only the scrim to the screen edges; all text stays inside safe margins.
    Rectangle {
        x: -Tokens.safeX
        y: -6 * Tokens.spaceXL
        width: card.width + 2 * Tokens.safeX
        height: card.height + Tokens.safeY + 6 * Tokens.spaceXL
        gradient: Gradient {
            // Smooth ease-out (alpha = 0.9 * (1 - (1 - t)^1.8) + 0.1 * t^3): about 10% lighter in the middle, still full black at the screen edge.
            // A dedicated neutral token avoids grey/blue panel tint in the video fade.
            GradientStop { position: 0; color: card.fade(Tokens.videoScrim, Tokens.shade(0)) }
            GradientStop { position: 0.125; color: card.fade(Tokens.videoScrim, Tokens.shade(0.193)) }
            GradientStop { position: 0.25; color: card.fade(Tokens.videoScrim, Tokens.shade(0.366)) }
            GradientStop { position: 0.375; color: card.fade(Tokens.videoScrim, Tokens.shade(0.519)) }
            GradientStop { position: 0.5; color: card.fade(Tokens.videoScrim, Tokens.shade(0.655)) }
            GradientStop { position: 0.625; color: card.fade(Tokens.videoScrim, Tokens.shade(0.770)) }
            GradientStop { position: 0.75; color: card.fade(Tokens.videoScrim, Tokens.shade(0.868)) }
            GradientStop { position: 0.875; color: card.fade(Tokens.videoScrim, Tokens.shade(0.945)) }
            GradientStop { position: 1; color: card.fade(Tokens.videoScrim, Tokens.shade(1.000)) }
        }
    }
    Item {
        id: body
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: card.contentHeight

        // Picon tile, then number and name on one line.
        Item {
            id: identity
            objectName: "cinematicIdentity"
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Tokens.spaceXL * 4
            ChannelLogo {
                bare: true   // real picon without a tile; the name tile stays
                id: logo
                anchors.top: parent.top
                anchors.topMargin: Math.round((card.contentHeight - card.piconHeight - card.mirrorGap - card.mirrorHeight) / 2)
                anchors.horizontalCenter: parent.horizontalCenter
                height: card.piconHeight
                width: Math.round(height * 16 / 9)
                name: card.channel.name || ""
                picon: card.channel.picon || ""
            }
            // Mirror: the picon's lower part flipped, fading out (graphics chip only; none on the software drawing).
            ShaderEffectSource {
                id: logoMirror
                visible: false
                width: logo.width
                height: card.mirrorHeight
                sourceItem: logo
                readonly property real part: Math.min(logo.height, card.mirrorHeight * card.mirrorSqueeze)
                sourceRect: Qt.rect(0, logo.height - part, logo.width, part)
            }
            Rectangle {
                id: mirrorMask
                visible: false
                width: logoMirror.width
                height: logoMirror.height
                layer.enabled: true
                gradient: Gradient {
                    // drawn upside down (the effect is flipped): bottom = right under the picon.
                    // Never seen: only its opacity is used as a mask, so its white is not a theme colour.
                    GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0) }
                    GradientStop { position: Math.max(0.01, Math.min(0.99, 1 - card.mirrorHalfAt)); color: Qt.rgba(1, 1, 1, 0.5) }
                    GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 1) }
                }
            }
            MultiEffect {
                visible: GraphicsInfo.api !== GraphicsInfo.Software
                anchors.top: logo.bottom
                anchors.topMargin: card.mirrorGap
                anchors.horizontalCenter: logo.horizontalCenter
                width: logoMirror.width
                height: logoMirror.height
                source: logoMirror
                maskEnabled: true
                maskSource: mirrorMask
                // smooth fade (other values give all-or-nothing; see ui/tools/mirror-lab.qml)
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
                autoPaddingEnabled: false
                opacity: card.mirrorStrength
                transform: Scale { origin.y: logoMirror.height / 2; yScale: -1 }
            }
        }
        Divider {
            id: leftDivider
            anchors.left: identity.right
            anchors.leftMargin: Tokens.spaceL
            anchors.top: parent.top
            anchors.bottom: parent.bottom
        }

        // Programme only: Now line, title, progress, Next line. Every row keeps its place.
        Item {
            id: epg
            objectName: "cinematicEpg"
            anchors.left: leftDivider.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: rightDivider.left
            anchors.rightMargin: Tokens.spaceL
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            // Compact stack (name, title, progress, Next) with one small gap, centred in the card.
            readonly property int nameLine: 40
            readonly property int gap: Tokens.spaceS - 4
            readonly property real offset: Math.max(0, (height - nameLine - card.titleLine - 6 - card.rowLine - 3 * gap) / 2)

            Item {
                id: nowRow
                objectName: "infobarTimeline"
                anchors.top: parent.top
                anchors.topMargin: epg.offset
                width: parent.width
                height: epg.nameLine
                Row {
                    anchors.left: parent.left
                    height: parent.height
                    spacing: Tokens.spaceS
                    // Channel number and name (where "Now" used to be)
                    Row {
                        id: nameRow
                        height: parent.height
                        spacing: Tokens.spaceXS * 1.5
                        LineText {
                            id: numberText
                            visible: !card.iptv && card.channel.number > 0
                            height: parent.height
                            text: card.ltr(card.channel.number || "")
                            color: Tokens.accentHi
                            font.pixelSize: Tokens.textSubtitle
                            font.weight: Tokens.weightBold
                        }
                        LineText {
                            width: Math.min(implicitWidth, epg.width * 0.4 - (numberText.visible ? numberText.width + parent.spacing : 0))
                            height: parent.height
                            text: card.channel.name || qsTr("No channel")
                            color: Tokens.textPrimary
                            font.pixelSize: Tokens.textSubtitle
                            font.weight: Tokens.weightSemibold
                            elide: Text.ElideRight
                        }
                    }
                }
                LineText {
                    anchors.right: parent.right
                    height: parent.height
                    visible: card.timedProgramme
                    text: card.timedProgramme ? qsTr("%1 min left").arg(card.ltr(Math.max(0, Math.ceil((card.programme.end - card.now) / 60)))) : ""
                    color: Tokens.live
                }
            }
            // "Now" and its time, left of the programme title (where the channel name was)
            Row {
                id: nowLabel
                anchors.left: parent.left
                anchors.verticalCenter: titleText.verticalCenter
                height: card.rowLine
                spacing: Tokens.spaceS
                LineText { height: parent.height; text: qsTr("Now"); color: Tokens.accentHi; font.weight: Tokens.weightSemibold }
                LineText {
                    visible: card.timedProgramme
                    height: parent.height
                    text: card.timedProgramme ? card.time(card.programme.start) + " – " + card.time(card.programme.end) : ""
                }
            }
            LineText {
                id: titleText
                anchors.top: nowRow.bottom
                anchors.topMargin: epg.gap
                anchors.left: nowLabel.right
                anchors.leftMargin: Tokens.spaceS
                width: parent.width - nowLabel.width - Tokens.spaceS
                height: card.titleLine
                readonly property bool known: !!card.programme.title
                text: known ? card.programme.title : qsTr("No programme info")
                color: known ? Tokens.textPrimary : Tokens.textSecondary
                font.pixelSize: known ? Tokens.textLogo : Tokens.textLabel
                font.weight: known ? Tokens.weightSemibold : Tokens.weightRegular
                maximumLineCount: 1
                elide: Text.ElideRight
            }
            ProgressLine {
                id: progress
                objectName: "infobarTimeline"
                anchors.top: titleText.bottom
                anchors.topMargin: epg.gap
                width: parent.width
                height: 6
                // No guide: a faint empty track keeps the rhythm of the card.
                color: card.fade(Tokens.textPrimary, card.timedProgramme ? 0.18 : 0.07)
                value: card.timedProgramme ? (card.now - card.programme.start) / (card.programme.end - card.programme.start) : 0
                fill: Tokens.accentHi
                // Glowing dot at the current position (two soft rings, no shader; only with a timed programme).
                Item {
                    visible: card.timedProgramme
                    readonly property real at: parent.width * Math.max(0, Math.min(1, parent.value))
                    anchors.left: parent.left
                    anchors.leftMargin: at
                    anchors.verticalCenter: parent.verticalCenter
                    width: 0
                    height: 0
                    Rectangle { anchors.centerIn: parent; width: 30; height: 30; radius: 15; color: card.fade(Tokens.accentHi, 0.18) }
                    Rectangle { anchors.centerIn: parent; width: 22; height: 22; radius: 11; color: card.fade(Tokens.accentHi, 0.32) }
                    Rectangle { anchors.centerIn: parent; width: 14; height: 14; radius: 7; color: Tokens.textPrimary }
                }
            }
            Row {
                anchors.top: progress.bottom
                anchors.topMargin: epg.gap
                width: parent.width
                height: card.rowLine
                spacing: Tokens.spaceS
                opacity: 0.7   // Next is quieter than Now
                LineText { id: nextHeading; height: parent.height; text: qsTr("Next"); color: Tokens.accentHi; font.weight: Tokens.weightSemibold }
                LineText { id: nextTime; height: parent.height; text: card.numeric(card.nextProgramme.start) ? card.time(card.nextProgramme.start) : "" }
                LineText {
                    width: Math.max(0, parent.width - nextHeading.width - nextTime.width - nextDuration.width - 3 * parent.spacing)
                    height: parent.height
                    // No guide for the next programme: a dim placeholder keeps the row (and the card) steady.
                    text: card.hasNext ? card.nextProgramme.title : qsTr("No programme info")
                    color: card.hasNext ? Tokens.textPrimary : Tokens.textSecondary
                    font.pixelSize: Tokens.textBody
                    elide: Text.ElideRight
                }
                LineText {
                    id: nextDuration
                    height: parent.height
                    text: card.numeric(card.nextProgramme.start) && card.numeric(card.nextProgramme.end) && card.nextProgramme.end > card.nextProgramme.start
                          ? qsTr("%1 min").arg(card.ltr(Math.round((card.nextProgramme.end - card.nextProgramme.start) / 60))) : ""
                }
            }
        }
        Divider {
            id: rightDivider
            anchors.right: status.left
            anchors.rightMargin: Tokens.spaceL
            anchors.top: parent.top
            anchors.bottom: parent.bottom
        }

        // Picture badges or stream state with date and clock; source; features; reception.
        Item {
            id: status
            objectName: "cinematicStatus"
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Tokens.spaceXL * 9 + Tokens.spaceS
            readonly property real gap: (height - 40 - card.rowLine - 32 - 30) / 3

            Item {
                id: topRow
                anchors.top: parent.top
                width: parent.width
                height: 40
                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Tokens.spaceXS * 0.75
                    Repeater {
                        model: card.iptv ? [] : card.pictureBadges
                        delegate: Chip {
                            required property var modelData
                            text: modelData
                            tone: card.fade(Tokens.accentHi, 0.20)
                        }
                    }
                    Rectangle {
                        visible: card.iptv && ["playing", "stopped", "starting", "reconnecting"].includes(card.streamState)
                        readonly property bool playing: card.streamState === "playing"
                        readonly property color ink: playing ? Tokens.ok : Tokens.warn
                        width: stateRow.implicitWidth + 2 * Tokens.spaceS * 0.75
                        height: 32
                        radius: Tokens.radiusS * 0.85
                        color: card.fade(ink, 0.18)
                        Row {
                            id: stateRow
                            anchors.centerIn: parent
                            spacing: Tokens.spaceXS
                            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: parent.parent.ink }
                            LineText {
                                text: parent.parent.playing ? qsTr("Playing") : card.streamState === "stopped" ? qsTr("Stopped")
                                    : card.streamState === "reconnecting" ? qsTr("Reconnecting…") : qsTr("Starting…")
                                color: parent.parent.ink
                                font.weight: Tokens.weightSemibold
                            }
                        }
                    }
                }
                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Tokens.spaceS * 0.875
                    LineText {
                        objectName: "infobarDate"
                        anchors.baseline: timeText.baseline
                        text: card.latinDigits(new Date(card.now * 1000).toLocaleDateString(Qt.locale(Language.code), "ddd d MMM"))
                    }
                    LineText {
                        id: timeText
                        objectName: "infobarClock"
                        text: card.time(card.now)
                        color: Tokens.textPrimary
                        font.pixelSize: Tokens.textLogo
                        font.weight: Tokens.weightSemibold
                    }
                }
            }
            Row {
                id: sourceRow
                anchors.top: topRow.bottom
                anchors.topMargin: status.gap
                width: parent.width
                height: card.rowLine
                spacing: Tokens.spaceS * 0.625
                visible: card.sourceText !== "" || card.resolutionText !== ""
                AppIcon {
                    id: sourceGlyph
                    anchors.verticalCenter: parent.verticalCenter
                    width: Tokens.spaceM
                    height: Tokens.spaceM
                    kind: card.sourceIcon
                    tone: Tokens.textSecondary
                }
                LineText {
                    width: parent.width - sourceGlyph.width - resolution.width - 2 * parent.spacing
                    height: parent.height
                    text: card.sourceText
                    elide: Text.ElideRight
                }
                // Picture size at the end of the line, tuner and IPTV alike.
                LineText {
                    id: resolution
                    objectName: "cinematicResolution"
                    width: implicitWidth
                    height: parent.height
                    text: card.resolutionText
                    color: Tokens.textPrimary
                }
            }
            Row {
                anchors.top: sourceRow.bottom
                anchors.topMargin: status.gap
                height: 32
                spacing: Tokens.spaceXS * 0.75
                Repeater {
                    model: card.featureBadges
                    delegate: Chip {
                        required property var modelData
                        text: modelData.text
                        tone: modelData.accent ? card.fade(Tokens.accentHi, 0.20) : card.fade(Tokens.textPrimary, 0.16)
                        opacity: modelData.on ? 1 : 0.3
                    }
                }
            }
            Row {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 30
                spacing: Tokens.spaceL
                opacity: card.hasSnr || card.hasStrength ? 1 : 0
                // Both readings share one full-width row; each bar stretches up to its value (short SNR / SIG words).
                readonly property real both: card.hasSnr && card.hasStrength ? 1 : 0
                Item {
                    visible: card.hasSnr
                    width: parent.both ? (parent.width - parent.spacing) * 0.6 : parent.width
                    height: parent.height
                    LineText { id: snrLabel; anchors.left: parent.left; height: parent.height; text: qsTr("SNR") }
                    LineText {
                        id: snrValue
                        anchors.right: parent.right
                        height: parent.height
                        text: card.ltr((card.numeric(card.quality) ? Math.round(card.quality) + " %" : "")
                              + (card.numeric(card.quality) && card.numeric(card.snrDb) ? " · " : "")
                              + (card.numeric(card.snrDb) ? Number(card.snrDb).toFixed(1) + " dB" : ""))
                        color: Tokens.textPrimary
                    }
                    ProgressLine {
                        anchors.left: snrLabel.right
                        anchors.leftMargin: Tokens.spaceXS
                        anchors.right: snrValue.left
                        anchors.rightMargin: Tokens.spaceXS
                        anchors.verticalCenter: parent.verticalCenter
                        height: 6
                        visible: card.numeric(card.quality)
                        value: card.numeric(card.quality) ? Number(card.quality) / 100 : 0
                        fill: Tokens.accentHi
                    }
                }
                Item {
                    visible: card.hasStrength
                    width: parent.both ? (parent.width - parent.spacing) * 0.4 : parent.width
                    height: parent.height
                    LineText { id: sigLabel; anchors.left: parent.left; height: parent.height; text: qsTr("SIG") }
                    LineText {
                        id: sigValue
                        anchors.right: parent.right
                        height: parent.height
                        text: card.numeric(card.info.strength) ? card.ltr(Math.round(card.info.strength) + " %") : ""
                        color: Tokens.textPrimary
                    }
                    ProgressLine {
                        anchors.left: sigLabel.right
                        anchors.leftMargin: Tokens.spaceXS
                        anchors.right: sigValue.left
                        anchors.rightMargin: Tokens.spaceXS
                        anchors.verticalCenter: parent.verticalCenter
                        height: 6
                        value: Number(card.info.strength || 0) / 100
                        fill: Tokens.accentHi
                    }
                }
            }
        }
    }
}
