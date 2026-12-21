import QtQuick
import NoNameOS

// Infobar (Design v1 layout): picon with the channel number under it, the programme on
// now with its timeline, the next two programmes, then format badges,
// source/signal and the clock. Shown over the live picture.
// IPTV (iptvChannel set, from Backend.iptvPlaying): the channel's logo or name tile, the provider's
// now/next, "IPTV" and the account's name in place of the signal; "Stopped" when the last channel
// asked for did not start. Satellite channels are shown exactly as before.
// "Detailed" style (Settings > Interface > Infobar style): the same top part, with the picture badges and the
// clock on the title row and the reception on the Next row (no extra rows). IPTV looks the same in both styles.
Rectangle {
    id: bar
    objectName: "infobar"

    property string ref: ""
    property var iptvChannel: ({})
    property bool signalActive: true   // false while the bar is hidden: the box is not asked
    readonly property bool iptv: iptvChannel.key !== undefined
    // Style (DECISIONS "Styles shipped separately in the store"): the profile's choice, looked up in Styles.
    // Minimal and Detailed are drawn here; every other style is a file (built in, or a style package from
    // the store) loaded below and given this bar as its data (ui/styles/README.md, contract 1).
    // A style that is not installed or does not load falls back to Minimal; the saved choice stays.
    // Direction (Settings > Interface > Infobar direction, owner 13 Dec): in Arabic the bar follows the
    // language (mirrored) or keeps the left-to-right layout, as most guide texts are in Latin letters.
    readonly property bool mirrored: Language.rtl
        && (Settings.revision >= 0 ? Settings.value("infobarDirection", "language") : "language") !== "ltr"
    LayoutMirroring.enabled: mirrored
    LayoutMirroring.childrenInherit: true
    readonly property string styleName: Settings.revision >= 0 ? Settings.value("infobarStyle", "broadcast") : "broadcast"
    readonly property var style: Styles.revision >= 0 ? Styles.find("infobar", styleName) : ({})
    readonly property string styleUrl: style.url || ""
    property bool styleFailed: false
    readonly property bool external: styleUrl !== "" && !styleFailed
    readonly property bool detailed: styleName === "detailed"
    readonly property bool unified: external && styleName === "unified"
    readonly property bool cinematic: external && styleName === "cinematic"
    readonly property bool slate: external && styleName === "slate"
    readonly property bool ownBackground: external && !unified   // the style draws its own background
    readonly property Item styleItem: external ? styleView.item : null
    readonly property Item slateItem: slate ? styleView.item : null
    readonly property Item cinematicItem: cinematic ? styleView.item : null
    readonly property Item unifiedItem: unified ? styleView.item : null
    // Where Watch places the bar: the style's own frame, else the safe area
    readonly property real frameX: external && style.frame && style.frame.x !== undefined ? style.frame.x : Tokens.safeX
    readonly property real frameBottom: external && style.frame && style.frame.bottom !== undefined ? style.frame.bottom : Tokens.safeY
    readonly property string topUrl: external ? (style.topUrl || "") : ""
    readonly property bool fullRows: detailed   // IPTV too: same rows, its own badges and source
    readonly property real now: clock.now

    readonly property var iptvGuide: iptv ? (Backend.iptvEpgRevision < 0 ? {} : Backend.iptvNowNext(iptvChannel.account, iptvChannel.key)) : ({})
    readonly property var channel: iptv ? iptvChannel : Backend.channel(ref)
    readonly property var programme: iptv ? (iptvGuide.now || {})
        : ref ? ((Backend.epgRevision < 0 ? (Backend.nowNext(ref)) : (Backend.nowNext(ref))).now || {}) : {}
    readonly property var nextOnes: iptv ? (iptvGuide.next && iptvGuide.next.title ? [iptvGuide.next] : [])
        : ref ? (Backend.epgRevision < 0 ? (Backend.upcoming(ref)) : (Backend.upcoming(ref))) : []
    readonly property var info: iptv ? ({ source: qsTr("IPTV") })
        : ref ? (Backend.epgRevision < 0 ? (Backend.serviceInfo(ref)) : (Backend.serviceInfo(ref))) : {}
    readonly property var tuner: Backend.tunerSignal || ({})
    // IPTV: "playing", "stopped", or while the picture is not there yet (bridge 0.67) "starting" / "reconnecting"
    readonly property string streamState: iptv ? (iptvChannel.state === "playing" && iptvChannel.phase ? iptvChannel.phase
                                                  : (iptvChannel.state || "")) : ""
    readonly property bool streamWaiting: streamState === "starting" || streamState === "reconnecting"
    readonly property string waitWord: streamState === "reconnecting" ? qsTr("Reconnecting…") : qsTr("Starting…")
    // IPTV (Detailed, Slate): picture size of the stream Enigma2 plays, asked every 2 s only while the bar shows.
    readonly property bool streamDetails: detailed || (external && (style.needs || []).length > 0)
    readonly property var video: iptv ? (streamDetails && streamState === "playing" && Backend.epgRevision >= 0 ? Backend.playingVideo() : ({}))
                                      : (info.video || ({}))

    function time(seconds) {
        return Qt.formatTime(new Date(seconds * 1000), "hh:mm")
    }
    function fade(color, alpha) {
        return Qt.rgba(color.r, color.g, color.b, alpha)
    }
    function ltr(text) { return "⁦" + text + "⁩" }   // stays left to right in Arabic
    function valid(value) { return value !== undefined && value !== null && value !== "" }
    function orbital(value) {
        if (!valid(value)) return ""
        const n = Number(value)
        return ltr((Math.abs(n) / 10).toFixed(1) + "°" + (n < 0 ? "W" : "E"))
    }
    function tunerName() {
        if (tuner.source !== "tuner") return ""
        const name = valid(tuner.slot) ? qsTr("Tuner %1").arg(ltr(tuner.slot)) : qsTr("Tuner")
        const position = orbital(tuner.orbpos)
        return position ? name + " · " + position : name
    }
    // Tuner line with the transponder: "Tuner A · 19.2°E · 11778 V" (satellite) or "Tuner B · DVB-T · 474 MHz".
    // Parts the box did not give are left out. Used by the Cinematic style.
    function tunerDetail() {
        const name = tunerName()
        if (!name) return ""
        const parts = [name]
        const satellite = tuner.orbpos !== undefined && tuner.orbpos !== null && tuner.orbpos !== ""
        if (!satellite && valid(tuner.tunerType)) parts.push(ltr(tuner.tunerType))
        if (valid(tuner.frequency) && Number(tuner.frequency) > 0)
            parts.push(ltr(Math.round(Number(tuner.frequency)) + (satellite ? (valid(tuner.pol) ? " " + tuner.pol : "") : " MHz")))
        return parts.join(" · ")
    }
    function receptionSource() { return info.source || tunerName() || "–" }
    // Picture badges from what the box reports about the picture.
    readonly property var badges: {
        const list = []
        if (iptv && !detailed)   // the PC receives no IPTV picture: only whether it plays
            return iptvChannel.state === "stopped" ? [{ text: qsTr("Stopped"), hi: false }]
                 : streamWaiting ? [{ text: waitWord, hi: false }] : []
        const h = Number(video.height || 0)
        if (detailed) {
            // Detailed: a fixed set of tiles, dimmed when the channel does not have it (as in Slate).
            if (iptv && streamState === "stopped") list.push({ text: qsTr("Stopped"), on: true, warn: true })
            if (iptv && streamWaiting) list.push({ text: waitWord, on: true, warn: true })
            if (h >= 2160) list.push({ text: "UHD", on: true })
            else if (h >= 720 || (!iptv && channel.hd)) list.push({ text: "HD", on: true })
            else if (h > 0) list.push({ text: "SD", on: true })
            else list.push({ text: "HD", on: false })
            if (video.width > 0 && h > 0) list.push({ text: ltr(video.width + " × " + h), on: true })
            const shape = video.wide !== undefined && video.wide !== null
            list.push({ text: shape && !video.wide ? "4:3" : "16:9", on: shape })
            list.push({ text: qsTr("DOLBY"), on: hasDolby })
            list.push({ text: qsTr("SUB"), on: subtitleTracks.length > 0 })
            list.push({ text: qsTr("TXT"), on: !iptv && (info.txt === true || subtitleTracks.some(t => t.kind === "teletext")) })
            list.push({ text: qsTr("CRYPT"), on: !iptv && channel.encrypted === true, warn: true })
            return list
        }
        if (h >= 2160) list.push({ text: "UHD", hi: true })
        else if (h >= 720) list.push({ text: "HD", hi: true })
        else if (h > 0) list.push({ text: "SD", hi: false })
        else if (channel.hd) list.push({ text: "HD", hi: true })
        if (video.wide !== undefined && video.wide !== null) list.push({ text: video.wide ? "16:9" : "4:3", hi: false })
        if (channel.encrypted) list.push({ text: qsTr("Encrypted"), hi: false })
        return list
    }
    // Detailed and Slate: audio and subtitles of the channel playing now (asked once per channel, as in Cinematic).
    // IPTV: none while starting or reconnecting (the last channel's tracks would still be there, Trio 18 Dec).
    readonly property var trackData: streamDetails && !streamWaiting ? (Backend.tracks || ({})) : ({})
    readonly property var subtitleTracks: trackData.available ? (trackData.subtitles || []) : []
    readonly property bool hasDolby: (trackData.available ? (trackData.audio || []) : [])
        .some(a => /ac-?3|dolby|dd\+?/i.test((a.description || "") + " " + (a.codec || "")))
    // IPTV: asked once the stream plays and again once its picture is known (tracks come after the start).
    function refreshTracks() { if (streamDetails && (iptv ? streamState === "playing" : !!ref)) Backend.loadTracks() }
    onRefChanged: refreshTracks()
    onStreamStateChanged: refreshTracks()
    readonly property string pictureSize: iptv && video.width > 0 ? video.width + "x" + video.height : ""
    onPictureSizeChanged: if (iptv) refreshTracks()
    onStreamDetailsChanged: refreshTracks()
    Component.onCompleted: refreshTracks()

    height: external ? (styleView.item ? styleView.item.implicitHeight : Tokens.spaceXL * (unified ? 5 : 4)) : content.implicitHeight + 2 * Tokens.spaceL
    radius: Tokens.radiusL
    color: ownBackground ? bar.fade(Tokens.surface, 0) : Tokens.surface
    border.color: Tokens.line
    border.width: ownBackground ? 0 : 1

    Timer {
        interval: 1000
        repeat: true
        running: bar.signalActive && !bar.iptv && !!bar.ref
        triggeredOnStart: true
        onTriggered: Backend.loadInfobarSignal()
    }
    // Cinematic and Detailed on IPTV: picture size of the stream Enigma2 plays, only while the bar shows.
    Timer {
        interval: 2000
        repeat: true
        running: bar.signalActive && bar.iptv && (bar.cinematic || bar.streamDetails) && bar.iptvChannel.state === "playing"
        triggeredOnStart: true
        onTriggered: Backend.loadPlayingVideo()
    }

    function loadStyle() {
        styleFailed = false
        if (styleUrl !== "")
            styleView.setSource(styleUrl, { infobar: bar })
        else
            styleView.source = ""
    }
    onStyleUrlChanged: loadStyle()
    Loader {
        id: styleView
        anchors.fill: parent
        active: bar.styleUrl !== ""
        visible: bar.external
        Component.onCompleted: bar.loadStyle()
        onStatusChanged: if (status === Loader.Error) {
            console.warn("Infobar style did not load, Minimal used instead:", bar.styleName, bar.styleUrl)
            bar.styleFailed = true
        }
    }

    Item {
        id: content
        visible: !bar.external
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: implicitHeight
        anchors.margins: Tokens.spaceL
        anchors.leftMargin: Tokens.spaceXL
        anchors.rightMargin: Tokens.spaceXL
        implicitHeight: Math.max(middle.implicitHeight, side.implicitHeight, leftSide.implicitHeight)

        // ---- Left: picon, channel number under it ----
        Column {
            id: leftSide
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Tokens.spaceXS
            ChannelLogo {
                bare: true   // real picon without a tile; the name tile stays
                id: piconBox
                width: 144
                height: 90
                name: bar.channel.name || ""
                picon: bar.channel.picon || ""
            }
            Text {
                visible: bar.channel.number > 0   // IPTV: the row in the list played from (typed with the digits)
                width: piconBox.width
                horizontalAlignment: Text.AlignHCenter
                text: bar.channel.number || ""
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                font.weight: Tokens.weightBold
            }
            // Detailed IPTV: the channel's name in the number's place (no line above the title)
            Text {
                visible: bar.iptv && bar.fullRows
                width: piconBox.width
                horizontalAlignment: Text.AlignHCenter
                text: bar.channel.name || ""
                elide: Text.ElideRight
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                font.weight: Tokens.weightSemibold
            }
        }

        // ---- Middle: now, timeline, next ----
        Column {
            id: middle
            anchors.left: leftSide.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: bar.fullRows ? parent.right : side.left
            anchors.rightMargin: bar.fullRows ? 0 : Tokens.spaceL
            anchors.verticalCenter: parent.verticalCenter
            spacing: Tokens.spaceS

            // IPTV: the channel's name (a provider logo alone may not say it)
            Text {
                visible: bar.iptv && !bar.fullRows && !!bar.programme.title
                anchors.left: parent.left
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                text: bar.channel.name || ""
                elide: Text.ElideRight
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightMedium
            }
            Text {
                id: title
                anchors.left: parent.left
                width: bar.fullRows ? parent.width - titleRight.width - Tokens.spaceL : parent.width
                horizontalAlignment: Text.AlignLeft
                text: bar.programme.title || (bar.channel.name || "")
                elide: Text.ElideRight
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle
                font.weight: Tokens.weightSemibold
            }
            Row {
                anchors.left: parent.left
                width: parent.width
                spacing: Tokens.spaceS
                visible: bar.programme.start !== undefined
                objectName: "infobarTimeline"
                Text {
                    id: startTime
                    text: bar.programme.start ? bar.time(bar.programme.start) : ""
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                }
                ProgressLine {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - startTime.width - endTime.width - left.width - 3 * parent.spacing
                    value: bar.programme.start && bar.programme.end > bar.programme.start
                           ? Math.max(0, Math.min(1, (bar.now - bar.programme.start) / (bar.programme.end - bar.programme.start))) : 0
                }
                Text {
                    id: endTime
                    text: bar.programme.end ? bar.time(bar.programme.end) : ""
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                }
                Text {
                    id: left
                    text: bar.programme.end ? qsTr("%1 min left").arg(Math.max(0, Math.ceil((bar.programme.end - bar.now) / 60))) : ""
                    color: Tokens.live
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                }
            }
            Text {
                id: nextLine
                anchors.left: parent.left
                width: bar.fullRows ? parent.width - reception.width - Tokens.spaceL : parent.width
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                textFormat: Text.StyledText
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                text: {
                    if (!bar.programme.title)
                        return qsTr("No programme info")
                    if (bar.nextOnes.length === 0)
                        return ""
                    // Only the title is isolated (U+2068 ... U+2069): isolating "time title" let an
                    // Arabic title flip its own time to the other side. Now the time always comes
                    // first in the reading direction of the UI, whatever the title's language.
                    const parts = bar.nextOnes.map((p, i) => {
                        const item = bar.time(p.start) + " ⁨" + p.title.replace(/&/g, "&amp;").replace(/</g, "&lt;") + "⁩"
                        return i === 0 ? "<b>" + item + "</b>" : item
                    })
                    const separator = " · "
                    return qsTr("Next") + separator + parts.join(separator)
                }
            }
        }

        // Detailed: picture badges and the clock, level with the title
        Row {
            id: titleRight
            visible: bar.fullRows
            anchors.right: parent.right
            y: middle.y + title.y + (title.height - height) / 2
            spacing: Tokens.spaceXS
            // Badge tiles as in Slate: equal minimum width, dim grey text when the channel does not have it
            Repeater {
                model: bar.fullRows ? bar.badges : []
                delegate: Rectangle {
                    required property var modelData
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(76, detailedBadge.implicitWidth + 2 * Tokens.spaceS)
                    height: 40
                    radius: 6
                    color: bar.fade(Tokens.textPrimary, modelData.on ? 0.10 : 0.03)
                    border.width: 1
                    border.color: bar.fade(Tokens.textPrimary, 0.14)
                    Text {
                        id: detailedBadge
                        anchors.centerIn: parent
                        text: parent.modelData.text
                        color: !parent.modelData.on ? Tokens.textSecondary : parent.modelData.warn ? Tokens.warn : Tokens.textPrimary
                        opacity: parent.modelData.on ? 1 : 0.45
                        font.family: Tokens.fontFamily
                        font.pixelSize: 18   // small caps in a tile, as in Slate
                        font.weight: Tokens.weightBold
                    }
                }
            }
            Clock {
                id: titleClock
                objectName: "infobarClock"
                anchors.verticalCenter: parent.verticalCenter
                leftPadding: Tokens.spaceS
                font.pixelSize: Tokens.textLabel
            }
        }
        // Detailed: reception, level with the Next line
        Row {
            id: reception
            visible: bar.fullRows
            anchors.right: parent.right
            y: middle.y + nextLine.y + (nextLine.height - height) / 2
            spacing: Tokens.spaceM
            Text {
                visible: bar.iptv
                width: Math.min(implicitWidth, 480)   // a long account name stays in its corner
                elide: Text.ElideRight
                text: qsTr("IPTV") + (bar.iptvChannel.accountName ? " · " + bar.iptvChannel.accountName : "")
                color: Tokens.textPrimary; font.family: Tokens.fontFamily; font.pixelSize: Tokens.textSmall
            }
            Text { visible: !bar.iptv && bar.tunerDetail() !== ""; text: bar.tunerDetail(); color: Tokens.textPrimary; font.family: Tokens.fontFamily; font.pixelSize: Tokens.textSmall }
            Row {
                visible: !bar.iptv && (bar.valid(bar.info.snrPercent) || bar.valid(bar.info.snrDb) || bar.valid(bar.tuner.quality))
                spacing: Tokens.spaceXS
                Text { text: qsTr("SNR"); color: Tokens.textSecondary; font.family: Tokens.fontFamily; font.pixelSize: Tokens.textSmall }
                ProgressLine { anchors.verticalCenter: parent.verticalCenter; width: 90; height: 6; value: bar.valid(bar.info.snrPercent) ? Number(bar.info.snrPercent) / 100 : bar.valid(bar.tuner.quality) ? Number(bar.tuner.quality) / 100 : 0 }
                Text { text: bar.valid(bar.info.snrDb) ? bar.ltr(Number(bar.info.snrDb).toFixed(1) + " dB") : bar.valid(bar.tuner.snrDb) ? bar.ltr(Number(bar.tuner.snrDb).toFixed(1) + " dB") : bar.valid(bar.info.snrPercent) ? bar.ltr(Math.round(bar.info.snrPercent) + " %") : ""; color: Tokens.textPrimary; font.family: Tokens.fontFamily; font.pixelSize: Tokens.textSmall }
            }
            Row {
                visible: bar.valid(bar.info.strength)
                spacing: Tokens.spaceXS
                Text { text: qsTr("Signal"); color: Tokens.textSecondary; font.family: Tokens.fontFamily; font.pixelSize: Tokens.textSmall }
                ProgressLine { anchors.verticalCenter: parent.verticalCenter; width: 90; height: 6; value: Number(bar.info.strength) / 100 }
                Text { text: bar.ltr(Math.round(bar.info.strength) + " %"); color: Tokens.textPrimary; font.family: Tokens.fontFamily; font.pixelSize: Tokens.textSmall }
            }
            Text { visible: bar.valid(bar.info.ber); text: qsTr("Errors %1").arg(bar.ltr(bar.info.ber)); color: Number(bar.info.ber) > 0 ? Tokens.warn : Tokens.textSecondary; font.family: Tokens.fontFamily; font.pixelSize: Tokens.textSmall }
        }

        // ---- Right: badges, source/signal, clock ----
        Column {
            id: side
            visible: !bar.fullRows
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Tokens.spaceS

            Row {
                anchors.right: parent.right
                spacing: Tokens.spaceXS
                Repeater {
                    model: bar.badges
                    delegate: Rectangle {
                        required property var modelData
                        width: badge.implicitWidth + 2 * Tokens.spaceS
                        height: badge.implicitHeight + Tokens.spaceXS
                        radius: Tokens.radiusS / 2
                        color: "transparent"
                        border.width: 1
                        border.color: modelData.hi ? Tokens.ok : bar.fade(Tokens.textSecondary, 0.5)
                        Text {
                            id: badge
                            anchors.centerIn: parent
                            text: parent.modelData.text
                            color: parent.modelData.hi ? Tokens.ok : Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                            font.weight: Tokens.weightSemibold
                        }
                    }
                }
            }
            // Unknown values show "–"; real SNR and ECM come with the bridge (stage 6).
            Row {
                anchors.right: parent.right
                spacing: Tokens.spaceM
                Repeater {
                    model: bar.iptv ? [{ label: "", value: bar.info.source }, { label: "", value: bar.iptvChannel.accountName || "" }]
                        : [
                        { label: "", value: bar.receptionSource() },
                        { label: qsTr("SNR"), value: bar.info.snr || "–" },
                        { label: qsTr("ECM"), value: bar.info.ecm || "–" },
                    ]
                    delegate: Text {
                        required property var modelData
                        width: Math.min(implicitWidth, 360)   // a long IPTV account name stays in its corner
                        elide: Text.ElideRight
                        text: (modelData.label ? modelData.label + " " : "") + modelData.value
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                    }
                }
            }
            Clock {
                id: clock
                objectName: "infobarClock"
                anchors.right: parent.right
                font.pixelSize: Tokens.textLabel
            }
        }
    }
}
