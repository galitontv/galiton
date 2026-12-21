import QtQuick
import NoNameOS

// Native Slate Terracotta presentation. Artwork by dali44G, GPL-2.0-or-later like the rest of Galiton.
// Data and signal polling belong to Infobar; no additional requests or video processing.
Item {
    id: card
    objectName: "slateInfobar"
    required property var infobar
    readonly property var g: ({frameX:60, bottom:60, height:276, cardY:18, cardHeight:240,
        identityX:78, identityWidth:270, nowX:366, nowWidth:784, nextX:1168, nextWidth:402,
        clockX:1588, clockWidth:254, inset:24, gap:18, title:38, nextTitle:28, clock:55, radius:4})
    readonly property var programme: infobar.programme
    readonly property var nextProgramme: infobar.nextOnes.length ? infobar.nextOnes[0] : ({})
    readonly property var later: infobar.nextOnes.length > 1 ? infobar.nextOnes[1] : ({})
    readonly property var channel: infobar.channel
    readonly property var video: infobar.video
    readonly property bool iptv: infobar.iptv
    readonly property bool timed: numeric(programme.start) && numeric(programme.end) && programme.end > programme.start
    // Fixed set of badges; the ones the channel does not have are dimmed (on: false), as in Cinematic.
    // picture: picture size/shape badges (also shown on the picon card for satellite).
    readonly property var badges: {
        if (iptv && infobar.streamState === "stopped") return [{ text: qsTr("Stopped"), on: true, warn: true }]
        // "Starting…" / "Reconnecting…" (UI r178, bridge 0.67): one chip, as "Stopped", the grid's whole width
        if (iptv && infobar.streamState === "reconnecting") return [{ text: qsTr("Reconnecting…"), on: true, warn: true, wide: true }]
        if (iptv && infobar.streamState === "starting") return [{ text: qsTr("Starting…"), on: true, warn: true, wide: true }]
        const result = []
        const h = Number(video.height || 0)
        if (h >= 2160) result.push({ text: "UHD", on: true, picture: true })
        else if (h >= 720 || (!iptv && channel.hd === true)) result.push({ text: "HD", on: true, picture: true })
        else if (h > 0) result.push({ text: "SD", on: true, picture: true })
        else result.push({ text: "HD", on: false, picture: true })
        const shape = video.wide !== undefined && video.wide !== null
        result.push({ text: shape && !video.wide ? "4:3" : "16:9", on: shape, picture: true })
        // Two rows of three, always in this order (IPTV has no teletext or broadcast encryption: dimmed)
        result.push({ text: qsTr("DOLBY"), on: infobar.hasDolby })
        result.push({ text: qsTr("SUB"), on: infobar.subtitleTracks.length > 0 })
        result.push({ text: qsTr("TXT"), on: !iptv && (infobar.info.txt === true || infobar.subtitleTracks.some(t => t.kind === "teletext")) })
        result.push({ text: qsTr("CRYPT"), on: !iptv && channel.encrypted === true, warn: true })
        return result
    }
    function numeric(value) { return infobar.valid(value) && Number.isFinite(Number(value)) }
    function time(value) { return numeric(value) ? infobar.ltr(infobar.time(value)) : "" }
    function range(p) { return numeric(p.start) && numeric(p.end) ? time(p.start) + " \u2013 " + time(p.end) : "" }
    implicitHeight: g.height

    component Label: Text {
        textFormat: Text.PlainText
        horizontalAlignment: Text.AlignLeft
        color: Tokens.styleColor("infobar.slate", "text", "#d0dae5")
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSmall
        elide: Text.ElideRight
    }
    component Tag: Rectangle {
        property alias text: label.text
        property color tint: Tokens.styleColor("infobar.slate", "panel", "#18232d")
        width: label.implicitWidth + Tokens.spaceS
        height: Tokens.spaceL
        radius: card.g.radius
        color: tint
        Label {
            id: label
            anchors.centerIn: parent
            color: Tokens.styleColor("infobar.slate", "white", "#ffffff")
            font.weight: Tokens.weightBold
        }
    }
    Image {
        x: -card.g.frameX
        y: -44
        width: Tokens.canvasWidth
        height: 380
        source: "images/backdrop.png"
        mirror: Language.rtl
    }
    Item {
        id: identity
        objectName: "slateIdentity"
        anchors.left: parent.left
        anchors.leftMargin: card.g.identityX - card.g.frameX
        y: card.g.cardY
        width: card.g.identityWidth
        height: card.g.cardHeight
        Label {
            anchors.left: parent.left
            anchors.leftMargin: Tokens.spaceS
            y: 12
            width: 52
            height: 30
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: !card.iptv && card.channel.number > 0 ? card.infobar.ltr(card.channel.number) : ""
            color: Tokens.styleColor("infobar.slate", "white", "#ffffff")
        }
        Label {
            anchors.right: parent.right
            anchors.rightMargin: Tokens.spaceS
            y: 12
            width: 162
            height: 30
            horizontalAlignment: Text.AlignRight
            verticalAlignment: Text.AlignVCenter
            text: card.iptv ? qsTr("IPTV") : card.badges.filter(b => b.on && b.picture).map(b => b.text).join(" ")
            color: Tokens.styleColor("infobar.slate", "warm", "#ffd8a8")
        }
        ChannelLogo {
            bare: true   // real picon without a tile; the name tile stays
            anchors.horizontalCenter: parent.horizontalCenter
            y: 56
            width: 220
            height: 132
            name: card.channel.name || ""
            picon: card.channel.picon || ""
        }
        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 196
            width: parent.width - Tokens.spaceS
            height: 38
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            text: card.channel.name || qsTr("No channel")
            color: Tokens.styleColor("infobar.slate", "white", "#ffffff")
            font.pixelSize: Tokens.textBody
            font.weight: Tokens.weightSemibold
        }
    }
    Item {
        id: current
        objectName: "slateCurrent"
        anchors.left: parent.left
        anchors.leftMargin: card.g.nowX - card.g.frameX
        y: card.g.cardY
        width: card.g.nowWidth
        height: card.g.cardHeight
        Tag {
            id: nowTag
            anchors.left: parent.left
            anchors.leftMargin: card.g.inset
            y: 18
            text: qsTr("Now")
            tint: Tokens.styleColor("infobar.slate", "accent", "#e0523c")
        }
        Label {
            anchors.left: nowTag.right
            anchors.leftMargin: Tokens.spaceS
            y: 18
            width: 300
            height: Tokens.spaceL
            verticalAlignment: Text.AlignVCenter
            text: card.range(card.programme)
        }
        Label {
            objectName: "infobarTimeline"
            anchors.right: parent.right
            anchors.rightMargin: card.g.inset
            y: 18
            height: Tokens.spaceL
            width: 200
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignRight
            text: card.timed ? qsTr("%1 min left").arg(card.infobar.ltr(Math.max(0, Math.ceil((card.programme.end-card.infobar.now)/60)))) : ""
            color: Tokens.styleColor("infobar.slate", "warm", "#ffd8a8")
            font.weight: Tokens.weightSemibold
        }
        Label {
            anchors.left: parent.left
            anchors.leftMargin: card.g.inset
            y: 56
            width: parent.width - 2*card.g.inset
            height: 52
            text: card.programme.title || qsTr("Live television")
            color: Tokens.styleColor("infobar.slate", "white", "#ffffff")
            font.pixelSize: card.g.title
            font.weight: Tokens.weightSemibold
        }
        Label {
            anchors.left: parent.left
            anchors.leftMargin: card.g.inset
            y: 108
            width: parent.width - 2*card.g.inset
            height: 68
            text: card.programme.description || (card.programme.title ? "" : qsTr("No programme guide for this channel"))
            color: Tokens.styleColor("infobar.slate", "soft", "#efd7d0")
            wrapMode: Text.Wrap
            maximumLineCount: 2
        }
        Rectangle {
            id: progress
            objectName: "infobarTimeline"
            anchors.left: parent.left
            anchors.leftMargin: card.g.inset
            y: 198
            width: parent.width-2*card.g.inset
            height: 6
            visible: card.timed
            color: Tokens.styleColor("infobar.slate", "track", "#78000000")
            readonly property real fraction: card.timed ? Math.max(0,Math.min(1,(card.infobar.now-card.programme.start)/(card.programme.end-card.programme.start))) : 0
            Rectangle {
                anchors.left: parent.left
                width: parent.width*parent.fraction
                height: parent.height
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Language.rtl ? Tokens.styleColor("infobar.slate", "soft", "#efd7d0") : Tokens.styleColor("infobar.slate", "accentHi", "#ff7b54") }
                    GradientStop { position: 1; color: Language.rtl ? Tokens.styleColor("infobar.slate", "accentHi", "#ff7b54") : Tokens.styleColor("infobar.slate", "soft", "#efd7d0") }
                }
            }
        }
        Label { anchors.left: progress.left; y:210; width:160; text: card.timed ? card.time(card.programme.start) : "" }
        Label { anchors.right: progress.right; y:210; width:160; horizontalAlignment: Text.AlignRight; text: card.timed ? card.time(card.programme.end) : "" }
    }
    Item {
        id: nextCard
        objectName: "slateNext"
        anchors.left: parent.left
        anchors.leftMargin: card.g.nextX-card.g.frameX
        y: card.g.cardY
        width: card.g.nextWidth
        height: card.g.cardHeight
        Tag { id: nextTag; anchors.left: parent.left; anchors.leftMargin:22; y:18; text:qsTr("Next") }
        Label { anchors.left:nextTag.right; anchors.leftMargin:Tokens.spaceS; y:18; width:parent.width-nextTag.width-60; height:Tokens.spaceL; verticalAlignment:Text.AlignVCenter; text:card.range(card.nextProgramme) }
        Label {
            anchors.left: parent.left
            anchors.leftMargin:22
            y:60
            width:parent.width-44
            height:42
            text:card.nextProgramme.title || qsTr("Not announced")
            color:Tokens.styleColor("infobar.slate", "white", "#ffffff")
            font.pixelSize:card.g.nextTitle
            font.weight:Tokens.weightSemibold
        }
        Label {
            anchors.left:parent.left; anchors.leftMargin:22; y:104; width:parent.width-44; height:64
            wrapMode:Text.Wrap; maximumLineCount:2
            text:card.nextProgramme.description || (card.nextProgramme.title ? "" : qsTr("No upcoming programme in the guide"))
            color:Tokens.styleColor("infobar.slate", "muted", "#8a99a8")
        }
        Rectangle { anchors.left:parent.left; anchors.leftMargin:22; y:178; width:parent.width-44; height:1; color:Tokens.styleColor("infobar.slate", "line", "#343e4a") }
        Label {
            anchors.left:parent.left; anchors.leftMargin:22; y:186; width:parent.width-44; height:44
            verticalAlignment:Text.AlignVCenter
            text:card.later.title ? qsTr("Later") + "  " + card.time(card.later.start) + "  " + card.later.title : ""
            color:Tokens.styleColor("infobar.slate", "muted", "#8a99a8")
        }
    }
    Item {
        id: status
        objectName: "slateStatus"
        anchors.left:parent.left
        anchors.leftMargin:card.g.clockX-card.g.frameX
        y:card.g.cardY
        width:card.g.clockWidth
        height:card.g.cardHeight
        Label {
            objectName:"infobarClock"
            width:parent.width
            y:4; height:76
            text:card.time(card.infobar.now)
            horizontalAlignment:Text.AlignHCenter
            verticalAlignment:Text.AlignVCenter
            color:Tokens.styleColor("infobar.slate", "white", "#ffffff")
            font.pixelSize:card.g.clock
            font.weight:Tokens.weightSemibold
        }
        Label {
            width:parent.width; y:76; height:36
            horizontalAlignment:Text.AlignHCenter
            text:new Date(card.infobar.now*1000).toLocaleDateString(Qt.locale(Language.code),"ddd d MMM")
            color:Tokens.styleColor("infobar.slate", "muted", "#8a99a8")
        }
        Rectangle { anchors.horizontalCenter:parent.horizontalCenter; y:116; width:parent.width-40; height:1; color:Tokens.styleColor("infobar.slate", "line", "#343e4a") }
        // Badge tiles: equal size, three per row; dim grey text when the channel does not have it
        Grid {
            id: badgeGrid
            anchors.left:parent.left; anchors.leftMargin:14; y:132
            width:parent.width-28
            columns:3
            spacing:6
            Repeater {
                model:card.badges
                Rectangle {
                    required property var modelData
                    width:modelData.wide ? badgeGrid.width : (badgeGrid.width - 2 * badgeGrid.spacing) / 3
                    height:40
                    radius:6
                    color:modelData.on ? Tokens.styleColor("infobar.slate", "badge", "#1affffff") : Qt.rgba(1, 1, 1, 0.04)
                    border.width:1
                    border.color:Tokens.styleColor("infobar.slate", "line", "#343e4a")
                    Label {
                        anchors.centerIn:parent
                        width:parent.width - 4
                        horizontalAlignment:Text.AlignHCenter
                        font.pixelSize:18   // small caps in a tile, as in the skin artwork
                        text:parent.modelData.text
                        color:!parent.modelData.on ? Tokens.styleColor("infobar.slate", "muted", "#8a99a8") : parent.modelData.warn ? Tokens.styleColor("infobar.slate", "warm", "#ffd8a8") : Tokens.styleColor("infobar.slate", "white", "#ffffff")
                        opacity:parent.modelData.on ? 1 : 0.6
                        font.weight:Tokens.weightBold
                    }
                }
            }
        }
    }
}
