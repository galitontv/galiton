import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import NoNameOS

// Broadcast: built-in infobar style (5 Dec, owner's reference picture: white picon tile, big number, transponder
// lines and S/Q bars on the left; picture badges, now/next time chips, red progress and colour keys on the right).
// Built in like Unified (Styles::builtins), same contract 1 (ui/styles/README.md): reads only "infobar", never Backend. Parts the box does not send yet
// (coding systems, bitrate, favourite) are left out, not invented. 8 Dec: satellite name, symbol rate, PIDs and frame rate
// (bridge 0.49.0; an older bridge leaves them out).
Item {
    id: card
    objectName: "broadcastInfobar"
    required property var infobar
    readonly property bool iptv: infobar.iptv
    readonly property var channel: infobar.channel
    readonly property var programme: infobar.programme
    readonly property var nextProgramme: infobar.nextOnes.length > 0 ? infobar.nextOnes[0] : ({})
    readonly property var info: infobar.info
    readonly property var tuner: infobar.tuner
    readonly property var video: infobar.video
    readonly property real now: infobar.now
    function numeric(value) { return infobar.valid(value) && Number.isFinite(Number(value)) }
    function ltr(value) { return infobar.ltr(value) }
    function fade(color, alpha) { return infobar.fade(color, alpha) }
    function span(p) {
        return numeric(p.start) && numeric(p.end) && p.end > p.start
               ? ltr(infobar.time(p.start) + " - " + infobar.time(p.end)) : ""
    }

    // Skin colours (theme.json group "infobar.broadcast")
    readonly property color red: Tokens.styleColor("infobar.broadcast", "red", "#e5243b")
    readonly property color plate: Tokens.styleColor("infobar.broadcast", "plate", "#ffffff")
    readonly property color shadeColor: Tokens.styleColor("infobar.broadcast", "shade", "#15162a")
    readonly property color strengthColor: Tokens.styleColor("infobar.broadcast", "strength", "#2f8fe0")
    readonly property color qualityColor: Tokens.styleColor("infobar.broadcast", "quality", "#3fc06a")
    readonly property color chipColor: fade(Tokens.textPrimary, 0.16)
    readonly property color dim: fade(Tokens.textPrimary, 0.55)

    // Reception
    readonly property var quality: numeric(info.snrPercent) ? info.snrPercent : tuner.quality
    readonly property bool hasQuality: !iptv && numeric(quality)
    readonly property bool hasStrength: !iptv && numeric(info.strength)
    readonly property bool satellite: !iptv && infobar.valid(tuner.orbpos)
    readonly property real frequency: !iptv && numeric(tuner.frequency) ? Number(tuner.frequency) : 0
    // Band from the transponder frequency (MHz): Ku 10.7-12.75 GHz, C 3.4-4.2 GHz
    readonly property string band: !satellite || frequency <= 0 ? ""
                                   : frequency >= 10700 ? qsTr("Ku-band") : frequency <= 4200 ? qsTr("C-band") : ""
    // IPTV line 1: "IPTV · group · account" (owner, 8 Dec: the parts no longer float apart)
    readonly property string positionLine: iptv ? [qsTr("IPTV"), channel.group || "", infobar.iptvChannel.accountName || ""].filter(s => s !== "").join(" · ")
        : satellite ? infobar.orbital(tuner.orbpos) + (band ? "  " + band : "")
        : infobar.valid(tuner.tunerType) ? ltr(tuner.tunerType) : (info.source || "")
    // Right end of the first line: the satellite's name from the box's list, else the tuner
    readonly property string tunerText: iptv ? ""
        : satellite && infobar.valid(tuner.satName) ? tuner.satName
        : infobar.valid(tuner.slot) ? qsTr("Tuner %1").arg(ltr(tuner.slot)) : ""
    // "11857 V 29700" (frequency, polarisation, symbol rate) or "474 MHz"
    readonly property string transponderText: frequency <= 0 ? ""
        : ltr(Math.round(frequency) + (satellite ? (infobar.valid(tuner.pol) ? " " + tuner.pol : "")
                                                   + (numeric(tuner.symbolRate) ? " " + tuner.symbolRate : "") : " MHz"))
    // "VPID:1010 APID:1021 SID:8210", the parts the box knows (technical names, not translated)
    readonly property string pidText: {
        if (iptv) return ""
        const parts = []
        if (numeric(tuner.vpid)) parts.push("VPID:" + tuner.vpid)
        if (numeric(tuner.apid)) parts.push("APID:" + tuner.apid)
        if (numeric(tuner.sid)) parts.push("SID:" + tuner.sid)
        return parts.length ? ltr(parts.join(" ")) : ""
    }
    // "1920 × 1080 / 25 fps"
    readonly property string resolutionText: {
        const size = Number(video.width) > 0 && Number(video.height) > 0 ? video.width + " × " + video.height : ""
        const rate = !iptv && numeric(tuner.fps) && Number(tuner.fps) > 0 ? tuner.fps + " fps" : ""
        return size && rate ? ltr(size + " / " + rate) : size || rate ? ltr(size || rate) : ""
    }
    readonly property var badges: {
        const result = []
        const h = Number(video.height || 0)
        if (h >= 2160) result.push("UHD")
        else if (h >= 720) result.push("HD")
        else if (h > 0) result.push("SD")
        else if (channel.hd === true) result.push("HD")
        if (video.wide !== undefined && video.wide !== null) result.push(ltr(video.wide ? "16:9" : "4:3"))
        // Sound and subtitles of the channel playing now (the tracks Enigma2 reports; technical names, not translated)
        if (hasDDPlus) result.push("DD+")
        else if (hasDD) result.push("DD")
        if (hasAD) result.push("AD")
        if (hasVO) result.push("VO")
        if (hasSub) result.push("SUB")
        if (hasTxt) result.push("TXT")
        return result
    }
    readonly property bool timedProgramme: numeric(programme.start) && numeric(programme.end) && programme.end > programme.start
    readonly property bool hasGuide: !!programme.title
    readonly property int minutesLeft: timedProgramme ? Math.max(0, Math.ceil((programme.end - now) / 60)) : -1

    // Audio and subtitle tracks (asked by the host bar once per channel: this style needs "video")
    readonly property var audioTracks: infobar.trackData.available ? (infobar.trackData.audio || []) : []
    readonly property var subTracks: infobar.subtitleTracks || []
    readonly property var activeAudio: audioTracks.find(a => a.active) || audioTracks[0] || ({})
    // Language code to a short tag: "fra" -> FR; "qaa" (original version) -> VO, "qad" (audio description) -> AD
    function lang(code) {
        const c = String(code || "").toLowerCase()
        const short = { fra: "FR", fre: "FR", eng: "EN", deu: "DE", ger: "DE", ara: "AR", spa: "ES", ita: "IT",
                        por: "PT", nld: "NL", dut: "NL", tur: "TR", rus: "RU", pol: "PL", qaa: "VO", qad: "AD", und: "", mis: "" }
        return c in short ? short[c] : c.slice(0, 3).toUpperCase()
    }
    function soundFormat(track) {
        const s = (track.description || "") + " " + (track.codec || "")
        return /ac-?3\+|e-?ac-?3|dd\+/i.test(s) ? "DD+" : /ac-?3|dolby|\bdd\b/i.test(s) ? "DD"
             : /aac/i.test(s) ? "AAC" : /mpeg|mp2|mp3/i.test(s) ? "MPEG" : ""
    }
    readonly property bool hasDDPlus: audioTracks.some(a => soundFormat(a) === "DD+")
    readonly property bool hasDD: audioTracks.some(a => soundFormat(a) === "DD")
    readonly property bool hasAD: audioTracks.some(a => String(a.language).toLowerCase() === "qad" || /audio ?desc|\bAD\b/i.test(a.description || ""))
    readonly property bool hasVO: audioTracks.some(a => String(a.language).toLowerCase() === "qaa" || /\bVO\b|original/i.test(a.description || ""))
    readonly property bool hasSub: subTracks.some(t => t.kind !== "teletext")
    readonly property bool hasTxt: !iptv && (info.txt === true || subTracks.some(t => t.kind === "teletext"))
    // Yellow key: "FR +2" (the language heard and how many others there are)
    // (a stream without a language: only "+1" when there are others, else nothing)
    readonly property string audioLabel: !audioTracks.length ? ""
        : [lang(activeAudio.language), audioTracks.length > 1 ? "+" + (audioTracks.length - 1) : ""].filter(s => s !== "").map(s => ltr(s)).join(" ")
    // No guide: what the channel carries, at most three rows
    readonly property var detailRows: {
        const rows = []
        if (audioTracks.length) {
            const parts = [lang(activeAudio.language), soundFormat(activeAudio)].filter(s => s !== "")
            rows.push({ label: qsTr("Audio"), value: ltr(parts.join(" · ") + (audioTracks.length > 1 ? "  (+" + (audioTracks.length - 1) + ")" : "")) })
        }
        if (iptv) {
            if (channel.group) rows.push({ label: qsTr("Group"), value: channel.group })
            rows.push({ label: qsTr("Guide"), value: qsTr("Match one in Apps › IPTV") })
        } else {
            const subs = subTracks.filter(t => t.kind !== "teletext").map(t => lang(t.language)).filter((l, i, all) => l && all.indexOf(l) === i)
            if (subs.length) rows.push({ label: qsTr("Subtitles"), value: ltr(subs.join(", ")) })
            if (hasTxt) rows.push({ label: qsTr("Teletext"), value: qsTr("Yes") })
        }
        return rows.slice(0, 3)
    }
    // IPTV line 2: the stream's state, picture size and sound
    readonly property string streamWord: infobar.streamState === "playing" ? qsTr("Playing")
        : infobar.streamState === "stopped" ? qsTr("Stopped")
        : infobar.streamState === "reconnecting" ? qsTr("Reconnecting…") : qsTr("Starting…")
    readonly property string iptvExtra: [resolutionText, soundFormat(activeAudio)].filter(s => s !== "").join(" · ")

    // Layout (1080p canvas): picon tile, number, name and three detail rows on the left; programme on the right
    readonly property int tile: 214
    readonly property int textStart: tile + 38
    readonly property int rightWidth: 660
    implicitHeight: 312

    component LineText: Text {
        textFormat: Text.PlainText
        horizontalAlignment: Text.AlignLeft
        verticalAlignment: Text.AlignVCenter
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
        elide: Text.ElideRight
        maximumLineCount: 1
    }
    component Meter: Row {
        property string label
        property var value
        property color fill
        spacing: Tokens.spaceS
        height: 30
        LineText { height: parent.height; text: parent.label; font.pixelSize: Tokens.textSmall }
        ProgressLine {
            anchors.verticalCenter: parent.verticalCenter
            width: 150
            height: 4
            color: card.fade(Tokens.textPrimary, 0.18)
            fill: parent.fill
            value: Number(parent.value || 0) / 100
        }
        LineText { height: parent.height; text: card.ltr(Math.round(Number(parent.value || 0)) + "%"); font.pixelSize: Tokens.textSmall }
    }
    component TimeRow: Item {
        property var entry: ({})
        property string fallback: ""
        width: parent.width
        height: 42
        Rectangle {
            id: timeChip
            anchors.left: parent.left
            visible: timeText.text !== ""
            width: timeText.implicitWidth + 2 * Tokens.spaceS
            height: parent.height
            radius: 4
            color: card.chipColor
            LineText { id: timeText; anchors.centerIn: parent; text: card.span(parent.parent.entry); font.pixelSize: Tokens.textLabel - 2 }
        }
        Rectangle {
            id: sep
            visible: timeChip.visible
            anchors.left: timeChip.right
            anchors.leftMargin: Tokens.spaceL
            anchors.verticalCenter: parent.verticalCenter
            width: 1
            height: 28
            color: card.fade(Tokens.textPrimary, 0.3)
        }
        LineText {
            anchors.left: timeChip.visible ? sep.right : parent.left
            anchors.leftMargin: timeChip.visible ? Tokens.spaceL : 0
            anchors.right: parent.right
            height: parent.height
            readonly property bool known: !!parent.entry.title
            text: known ? parent.entry.title : parent.fallback
            color: known ? Tokens.textPrimary : card.dim
            font.pixelSize: Tokens.textLabel - 2
        }
    }

    // Shade behind the bar, to the screen edges (text stays inside the safe area)
    Rectangle {
        x: -Tokens.safeX
        y: -200
        width: card.width + 2 * Tokens.safeX
        height: card.height + Tokens.safeY + 200
        gradient: Gradient {
            GradientStop { position: 0; color: card.fade(card.shadeColor, 0) }
            GradientStop { position: 0.25; color: card.fade(card.shadeColor, Tokens.shade(0.35)) }
            GradientStop { position: 0.5; color: card.fade(card.shadeColor, Tokens.shade(0.72)) }
            GradientStop { position: 0.75; color: card.fade(card.shadeColor, Tokens.shade(0.88)) }
            GradientStop { position: 1; color: card.fade(card.shadeColor, Tokens.shade(0.95)) }
        }
    }

    // ---- Left: picon on a Slate-style card with a fading mirror, in the tile's square (owner, 8 Dec) ----
    // The card (5:3, full tile width) keeps every picon readable: white, black or coloured logos. The mirror
    // under it reflects the card. A channel without a picon shows its name on the card, mirrored 1:1.
    readonly property int piconHeight: Math.round(tile * 132 / 220)
    readonly property int mirrorGap: 8
    readonly property int mirrorHeight: tile - piconHeight - mirrorGap
    readonly property real mirrorStrength: 0.5   // right under the picon
    readonly property real mirrorHalfAt: 0.45    // where it is half gone (0..1)
    // Card colours (theme.json group "infobar.broadcast"): graphite, a neutral mid-tone (8 Dec). White logos need a
    // dark card and black logos a light one: a mid-tone gives both about 4.5:1. Tried before: Slate terracotta,
    // steel blue (#3d6597, #2b4a75, #1d2c4a), full black (hides black picons).
    // Same colours as the "On a graphite card" logo choice unless a skin sets this infobar's own
    readonly property color cardTop: Tokens.styleColor("infobar.broadcast", "cardTop", Tokens.logoCardTop)
    readonly property color cardMiddle: Tokens.styleColor("infobar.broadcast", "cardMiddle", Tokens.logoCardMiddle)
    readonly property color cardBottom: Tokens.styleColor("infobar.broadcast", "cardBottom", Tokens.logoCardBottom)
    readonly property real cardSheen: 0.05   // glass sheen strength (0 = none)
    // "glass" (owner, 8 Dec): a flat see-through liquid glass card with an app-icon edge light (graphite glass,
    // the graphite mid-tone at 0.85, was tried and dropped). The video under our layer
    // cannot be blurred: the glass is tint, bright edges and highlights only.
    readonly property string cardStyle: "glass"
    readonly property bool glass: cardStyle === "glass"
    component CardBack: Rectangle {
        radius: card.glass ? 18 : 6
        clip: true
        border.width: card.glass ? 0 : 1   // glass: its rim is drawn below
        border.color: card.fade(Tokens.textPrimary, 0.24)
        gradient: card.glass ? null : solidFill
        color: card.fade(Tokens.textPrimary, 0.12)   // glass: one even see-through tint, no gradient
        property Gradient solidFill: Gradient {
            GradientStop { position: 0; color: card.cardTop }
            GradientStop { position: 0.52; color: card.cardMiddle }
            GradientStop { position: 1; color: card.cardBottom }
        }
        // Glass edge light (owner, 8 Dec: like an app launcher icon): a faint rim all round, and a bright rim that
        // shines at the top-left and bottom-right corners and fades out along the sides.
        Item {
            visible: card.glass
            anchors.fill: parent
            Rectangle {
                anchors.fill: parent
                radius: parent.parent.radius
                color: "transparent"
                border.width: 1
                border.color: card.fade(Tokens.textPrimary, 0.18)
            }
            Rectangle {
                id: brightRim
                visible: false
                layer.enabled: true
                anchors.fill: parent
                radius: parent.parent.radius
                color: "transparent"
                border.width: 2
                border.color: card.fade(Tokens.textPrimary, 0.95)
            }
            Shape {
                id: rimLight
                visible: false
                layer.enabled: true
                anchors.fill: parent
                // Never seen: only its opacity is used as a mask, so its white is not a theme colour.
                ShapePath {
                    strokeColor: "transparent"
                    fillGradient: ConicalGradient {
                        centerX: rimLight.width / 2
                        centerY: rimLight.height / 2
                        angle: 145   // 0 = right, turning counter-clockwise: 145 = towards the top-left corner
                        GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 1) }
                        GradientStop { position: 0.13; color: Qt.rgba(1, 1, 1, 0.08) }
                        GradientStop { position: 0.37; color: Qt.rgba(1, 1, 1, 0.08) }
                        GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 1) }
                        GradientStop { position: 0.63; color: Qt.rgba(1, 1, 1, 0.08) }
                        GradientStop { position: 0.87; color: Qt.rgba(1, 1, 1, 0.08) }
                        GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 1) }
                    }
                    startX: 0; startY: 0
                    PathLine { x: rimLight.width; y: 0 }
                    PathLine { x: rimLight.width; y: rimLight.height }
                    PathLine { x: 0; y: rimLight.height }
                    PathLine { x: 0; y: 0 }
                }
            }
            MultiEffect {
                anchors.fill: parent
                source: brightRim
                maskEnabled: true
                maskSource: rimLight
                maskThresholdMin: 0.5   // smooth fade (as the mirror)
                maskSpreadAtMin: 1.0
                autoPaddingEnabled: false
            }
        }
        Rectangle {   // darker towards the right: with the top-to-bottom fill it reads as a diagonal
            visible: !card.glass
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: card.fade(card.cardBottom, 0) }
                GradientStop { position: 1; color: card.fade(card.cardBottom, 0.45) }
            }
        }
        Rectangle {   // glass sheen: a slanted lighter band on the right
            x: Math.round(parent.width * 0.72)
            y: -parent.height * 0.25
            width: parent.width * 0.6
            height: parent.height * 1.5
            rotation: 12
            transformOrigin: Item.TopLeft
            visible: !card.glass && card.cardSheen > 0
            color: card.fade(Tokens.textPrimary, card.cardSheen)
        }
        Rectangle {   // thin highlight on the top edge
            visible: !card.glass
            x: parent.radius + 2
            y: 1
            width: parent.width - 2 * x
            height: 1
            color: card.fade(Tokens.textPrimary, 0.35)
        }
    }
    // No picon: the name, worked out once for the card and its mirror (same size in both)
    readonly property string cardName: logo.hasPicon ? "" : logo.shortName(logo.name)
    readonly property int cardNameSize: cardName ? logo.fitSize(cardName, tile - 2 * Tokens.spaceXS, piconHeight - 2 * Tokens.spaceXS) : 36
    component CardName: Text {
        text: card.cardName
        textFormat: Text.PlainText
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: card.cardNameSize
        font.weight: Tokens.weightBold
        wrapMode: Text.WordWrap
        maximumLineCount: 2
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
    }
    Item {
        id: plateTile
        objectName: "broadcastPicon"
        anchors.left: parent.left
        width: card.tile
        height: card.tile
        Item {
            id: face
            anchors.top: parent.top
            width: parent.width
            height: card.piconHeight
            CardBack { anchors.fill: parent }
            ChannelLogo {
                id: logo
                bare: true
                plainOnly: true   // the card is the only background
                visible: hasPicon
                anchors.fill: parent
                anchors.leftMargin: Tokens.spaceS
                anchors.rightMargin: Tokens.spaceS
                anchors.topMargin: Tokens.spaceXS
                anchors.bottomMargin: Tokens.spaceXS
                textSize: 36   // no picon: the name, bigger than in the lists, smaller for long names
                name: card.channel.name || ""
                picon: card.channel.picon || ""
            }
            CardName {
                visible: !logo.hasPicon
                anchors.fill: parent
                anchors.margins: Tokens.spaceXS
                verticalAlignment: Text.AlignVCenter
            }
        }
        // Mirror: the card's lower part flipped, fading out (graphics chip only; none on the software drawing)
        ShaderEffectSource {
            id: logoMirror
            visible: false
            width: face.width
            height: card.mirrorHeight
            sourceItem: face
            sourceRect: Qt.rect(0, face.height - card.mirrorHeight, face.width, card.mirrorHeight)
        }
        // No picon: the card's lower part and its name drawn again at 1:1, the name's last line right under the card
        Item {
            id: nameMirror
            visible: false
            layer.enabled: true
            clip: true
            width: face.width
            height: card.mirrorHeight
            CardBack { y: parent.height - face.height; width: parent.width; height: face.height }
            CardName {
                x: Tokens.spaceXS
                width: parent.width - 2 * Tokens.spaceXS
                height: face.height - 2 * Tokens.spaceXS
                y: parent.height - 8 - height   // flipped by the mirror: one or two lines are never cut
                verticalAlignment: Text.AlignBottom
            }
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
                GradientStop { position: 1 - card.mirrorHalfAt; color: Qt.rgba(1, 1, 1, 0.5) }
                GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 1) }
            }
        }
        MultiEffect {
            visible: GraphicsInfo.api !== GraphicsInfo.Software
            anchors.top: face.bottom
            anchors.topMargin: card.mirrorGap
            anchors.horizontalCenter: face.horizontalCenter
            width: logoMirror.width
            height: logoMirror.height
            source: logo.hasPicon ? logoMirror : nameMirror
            maskEnabled: true
            maskSource: mirrorMask
            maskThresholdMin: 0.5   // smooth fade (see ui/tools/mirror-lab.qml)
            maskSpreadAtMin: 1.0
            autoPaddingEnabled: false
            opacity: card.mirrorStrength
            transform: Scale { origin.y: logoMirror.height / 2; yScale: -1 }
        }
    }
    LineText {
        id: numberText
        objectName: "broadcastNumber"
        anchors.left: parent.left
        anchors.leftMargin: card.textStart
        y: 0
        height: 80
        visible: card.channel.number > 0
        text: card.ltr(String(card.channel.number || "").padStart(3, "0"))
        font.pixelSize: Tokens.textDisplay
        font.weight: Tokens.weightSemibold
    }
    LineText {
        objectName: "broadcastName"
        anchors.left: parent.left
        anchors.leftMargin: card.textStart
        y: 86
        width: card.width - card.rightWidth - card.textStart - Tokens.spaceL
        height: 52
        text: card.channel.name || qsTr("No channel")
        font.pixelSize: Tokens.textTitle - 4
        font.weight: Tokens.weightSemibold
        font.capitalization: Font.AllUppercase
    }
    // Position and band, satellite or tuner on the right; transponder and PIDs below.
    // The first line ends where the second does (at least 520 px), as in the owner's picture.
    readonly property int columnWidth: width - rightWidth - textStart - Tokens.spaceL
    Item {
        anchors.left: parent.left
        anchors.leftMargin: card.textStart
        y: 150
        width: card.iptv ? card.columnWidth : Math.min(card.columnWidth, Math.max(520, transponderText.width + pidsText.implicitWidth + Tokens.spaceS))
        height: 36
        LineText { id: posText; anchors.left: parent.left; width: Math.min(implicitWidth, parent.width * (card.iptv ? 1 : 0.55)); height: parent.height; text: card.positionLine }
        LineText {
            objectName: "broadcastTuner"
            anchors.left: posText.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: parent.right
            height: parent.height
            horizontalAlignment: Text.AlignRight
            text: card.tunerText
        }
    }
    // Transponder, then the PIDs dimmed (they give way first when the line is too long)
    Item {
        id: transponderLine
        anchors.left: parent.left
        anchors.leftMargin: card.textStart
        y: 190
        width: card.columnWidth
        height: 36
        LineText {
            id: transponderText
            objectName: "broadcastTransponder"
            anchors.left: parent.left
            width: Math.min(implicitWidth, parent.width)
            height: parent.height
            text: card.transponderText + (card.transponderText && card.pidText ? " /" : "")
        }
        LineText {
            id: pidsText
            objectName: "broadcastPids"
            anchors.left: card.transponderText ? transponderText.right : parent.left
            anchors.leftMargin: card.transponderText ? Tokens.spaceS : 0
            anchors.right: parent.right
            height: parent.height
            text: card.pidText
            color: card.dim
        }
        // IPTV: green dot and "Playing", then the picture size and the sound (no transponder, no PIDs)
        Row {
            visible: card.iptv
            height: parent.height
            spacing: Tokens.spaceS
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 14
                height: 14
                radius: 7
                color: card.infobar.streamState === "playing" ? card.qualityColor : card.infobar.streamWaiting ? Tokens.warn : card.red
            }
            LineText { height: parent.height; text: card.streamWord }
            LineText { height: parent.height; leftPadding: Tokens.spaceM; visible: text !== ""; text: card.iptvExtra }
        }
    }
    // Picture size under the tile (satellite and TNT; IPTV has it on line 2); signal bars
    LineText {
        objectName: "broadcastResolution"
        visible: !card.iptv
        y: 264
        anchors.horizontalCenter: plateTile.horizontalCenter   // centred under the tile, may be a little wider than it
        width: Math.min(implicitWidth, card.textStart - Tokens.spaceS)
        height: 30
        horizontalAlignment: Text.AlignHCenter
        text: card.resolutionText
        font.pixelSize: Tokens.textSmall
    }
    Row {
        anchors.left: parent.left
        anchors.leftMargin: card.textStart
        y: 264
        spacing: Tokens.spaceXL
        Meter { visible: card.hasStrength; label: qsTr("S:"); value: card.info.strength; fill: card.strengthColor }
        Meter { visible: card.hasQuality; label: qsTr("Q:"); value: card.quality; fill: card.qualityColor }
        // Signal-to-noise in dB, when the tuner gives it
        LineText {
            visible: card.hasQuality && card.numeric(card.tuner.snrDb)
            height: 30
            text: card.ltr(Number(card.tuner.snrDb).toFixed(1) + " dB")
            font.pixelSize: Tokens.textSmall
        }
    }

    // ---- Right: badges, now and next, progress, colour keys ----
    Item {
        id: right
        objectName: "broadcastProgramme"
        anchors.right: parent.right
        width: card.rightWidth
        height: parent.height

        Row {
            anchors.left: parent.left
            y: 12
            height: 42
            spacing: Tokens.spaceXS
            Repeater {
                model: card.iptv && card.infobar.streamState !== "playing" ? [] : card.badges
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    width: Math.max(58, badgeText.implicitWidth + 2 * Tokens.spaceS)
                    height: 42
                    radius: 4
                    color: index === 0 ? card.red : card.chipColor
                    LineText { id: badgeText; anchors.centerIn: parent; text: parent.modelData; font.weight: Tokens.weightMedium }
                }
            }
        }
        // Paid channel mark (coin), only on paid channels (owner, 8 Dec: no dimmed coin alone at the end)
        Rectangle {
            objectName: "broadcastPaid"
            visible: !card.iptv && card.channel.encrypted === true
            anchors.right: parent.right
            y: 14
            width: 38
            height: 38
            radius: 19
            color: "transparent"
            border.width: 3
            border.color: Tokens.textPrimary
            Text {
                anchors.centerIn: parent
                text: "$"
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightBold
            }
        }
        TimeRow { visible: card.hasGuide; y: 90; entry: card.programme; fallback: qsTr("No programme info") }
        TimeRow { visible: card.hasGuide; y: 150; entry: card.nextProgramme; fallback: "" }
        ProgressLine {
            objectName: "infobarTimeline"
            visible: card.hasGuide
            anchors.left: parent.left   // mirrors in Arabic (x does not)
            y: 222
            width: parent.width - (leftText.visible ? leftText.implicitWidth + Tokens.spaceL : 0)
            height: 6
            color: card.fade(Tokens.textPrimary, card.timedProgramme ? 0.22 : 0.08)
            fill: card.red
            value: card.timedProgramme ? (card.now - card.programme.start) / (card.programme.end - card.programme.start) : 0
        }
        // "55 min left" after the bar
        LineText {
            id: leftText
            visible: card.hasGuide && card.minutesLeft >= 0
            anchors.right: parent.right
            y: 210
            height: 30
            text: qsTr("%1 min left").arg(card.ltr(card.minutesLeft))
            color: card.dim
            font.pixelSize: Tokens.textSmall
        }
        // No guide: what the channel carries instead of an empty bar (owner, 8 Dec)
        Column {
            objectName: "broadcastNoGuide"
            visible: !card.hasGuide
            y: 70
            width: parent.width
            spacing: 2
            LineText {
                width: parent.width
                height: 44
                text: qsTr("No guide for this channel")
                font.pixelSize: Tokens.textLabel
                font.weight: Tokens.weightMedium
            }
            Repeater {
                model: card.detailRows
                delegate: Row {
                    required property var modelData
                    height: 36
                    spacing: Tokens.spaceM
                    LineText { width: 136; height: parent.height; text: parent.modelData.label; color: card.dim; font.pixelSize: Tokens.textSmall }
                    LineText { width: card.rightWidth - 136 - Tokens.spaceM; height: parent.height; text: parent.modelData.value; font.pixelSize: Tokens.textSmall + 2 }
                }
            }
        }
        // Only the keys that do something over live TV (Green: the Player panel, IPTV channels with bridge 0.66)
        Row {
            anchors.left: parent.left
            y: 264
            height: 30
            spacing: Tokens.spaceXL
            Repeater {
                model: (card.iptv && Backend.iptvPlayer.mode
                        ? [{ colour: Tokens.styleColor("infobar.broadcast", "green", "#43c98f"), text: qsTr("Player") }] : []).concat([
                    { colour: Tokens.styleColor("infobar.broadcast", "yellow", "#f2cf3a"), text: qsTr("Audio") + (card.audioLabel ? "  " + card.audioLabel : "") },
                    { colour: Tokens.styleColor("infobar.broadcast", "blue", "#3aa8e6"), text: qsTr("Apps") }
                ])
                delegate: Row {
                    required property var modelData
                    height: 30
                    spacing: Tokens.spaceS
                    Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 16; height: 16; color: parent.modelData.colour }
                    LineText { height: parent.height; text: parent.modelData.text }
                }
            }
        }
    }
}
