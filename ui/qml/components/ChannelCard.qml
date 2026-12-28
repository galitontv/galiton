import QtQuick
import NoNameOS

// A channel tile for Home's rows (Favourites, Recently watched; DECISIONS "Home rows"). Two styles, per profile
// (Settings "homeChannelTiles", read by HomeRow):
// - classic: the channel's coloured tile with its name (or the user's own picon drawn on it), the programme's
//   progress below it (none without guide data), then the programme on now.
// - piconLeft (DECISIONS "Home channel tiles with the picon on the left"): the picon in a square on the left of
//   the tile, on a see-through dark square (white logos stay readable); the channel's name, the programme on now
//   and its progress inside the tile on the right (mirrored in Arabic). No picon: the coloured name square.
// - titleInside (owner, 26 Dec; docs/mockups/home-tiles-colour.png): a larger 16:9 coloured tile that says
//   everything itself: the picon or name above, the programme on now and its progress inside at the bottom; the
//   tile in focus adds the minutes left, the channel playing now has a small dot.
// No number and no account label, for satellite and IPTV channels alike. Two sizes: small (two rows) and big
// (one row); the row gives the tile's size. Used as a delegate.
Item {
    id: card
    required property var modelData
    required property int index
    // Seconds since 1970, from the screen's clock (progress line)
    property real now: Date.now() / 1000
    property bool big: false
    property bool piconLeft: false
    // The Broadcast infobar's liquid glass card (FocusShine.GlassCard) instead of the coloured tile, the picon
    // straight on it: the "Liquid glass" channel tiles (owner, 13 Dec)
    property bool glassEdge: false
    // "Colour glass" channel tiles (owner, 22 Dec): the glass with the channel's colour glowing, no edge light
    property bool glowEdge: false
    property bool darkTile: false   // with glowEdge: the "Dark" style
    property bool plain: false      // "Plain colours" (owner, 26 Dec): one calm colour, as the Apps screen's tiles,
                                    // with the programme's progress inside at the bottom
    property bool titleInside: false
    // Nothing under the tile: everything is inside it
    readonly property bool inside: piconLeft || titleInside
    property int tileWidth: big ? 400 : 240
    property int tileHeight: big ? 180 : 108
    // Room above the tile for the focus lift and growth
    readonly property int liftRoom: Tokens.spaceS
    readonly property bool focused: ListView.isCurrentItem && ListView.view.activeFocus
    readonly property bool iptv: modelData.iptv === true
    readonly property var programme: iptv ? ((Backend.iptvEpgRevision < 0 ? {} : Backend.iptvNowNext(modelData.account, modelData.key)).now || {})
        : ((Backend.epgRevision < 0 ? (Backend.nowNext(modelData.ref)) : (Backend.nowNext(modelData.ref))).now || {})
    readonly property bool hasGuide: programme.start !== undefined
    width: tileWidth
    // The whole card's height, for the row (title line included)
    readonly property int fullHeight: liftRoom + tileHeight
                                      + (inside ? 0 : (plain ? 0 : Tokens.spaceXS + 6) + Tokens.spaceXS + titleLine.height)
    height: fullHeight

    function progress(p) {
        if (!p.start || p.end <= p.start)
            return 0
        return Math.max(0, Math.min(1, (now - p.start) / (p.end - p.start)))
    }

    Focusable {
        id: art
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.topMargin: card.liftRoom
        width: card.tileWidth
        height: card.tileHeight
        radius: Tokens.radiusM
        focusScale: 1.06
        focused: card.focused

        // Only the style in use is built (rows hold many tiles)
        Loader {
            anchors.fill: parent
            sourceComponent: card.glassEdge || card.glowEdge || card.plain ? glassFace : card.titleInside ? titleFace : card.piconLeft ? piconFace : logoFace
        }
        // Classic: the liquid glass edge light over the coloured tile (owner, 13 Dec); calmer on the dark backlit tiles
        Loader {
            anchors.fill: parent
            active: !card.glassEdge && !card.glowEdge && !card.plain && !card.piconLeft
            sourceComponent: Component {
                FocusShine.GlassRim { radius: Tokens.radiusM; calm: Tokens.homeTileLook === "backlit" }
            }
        }
    }

    Component {
        id: glassFace
        Item {
            Loader {
                anchors.fill: parent
                sourceComponent: card.plain ? plainBack : card.glowEdge ? glowBack : glassBack
            }
            Component {
                id: plainBack
                // The channel's hue, equally bright on every tile (AppFace.quietColour); a little stronger while selected
                Rectangle {
                    readonly property color hue: glassLogo.nameColor(card.modelData.name || "")
                    radius: Tokens.radiusM
                    color: Qt.hsla(Math.max(0, hue.hslHue), Math.min(hue.hslSaturation, card.focused ? 0.5 : 0.36), card.focused ? 0.38 : 0.3, 1)
                    border.width: 1
                    border.color: Tokens.line
                }
            }
            Component {
                id: glassBack
                FocusShine.GlassCard { radius: Tokens.radiusM }
            }
            Component {
                id: glowBack
                FocusShine.GlowCard { radius: Tokens.radiusM; tone: glassLogo.nameColor(card.modelData.name || ""); dark: card.darkTile; lit: card.focused }
            }
            ChannelLogo {
                id: glassLogo
                bare: true
                plainOnly: true   // the glass is the only background
                visible: hasPicon
                // The picon at the Classic tiles' size (owner, 13 Dec)
                anchors.fill: parent
                anchors.leftMargin: Math.round(parent.width * 0.14)
                anchors.rightMargin: anchors.leftMargin
                // a little higher over the progress line of "Plain colours"
                anchors.topMargin: Math.round(parent.height * (insideProgress.visible ? 0.13 : 0.2))
                anchors.bottomMargin: Math.round(parent.height * (insideProgress.visible ? 0.27 : 0.2))
                textSize: card.big ? Tokens.textSubtitle : Tokens.textLabel
                name: card.modelData.name || ""
                picon: card.modelData.picon || ""
            }
            // No picon: the name as a logo, on the glass
            Loader {
                anchors.fill: parent
                anchors.bottomMargin: insideProgress.visible ? Math.round(parent.height * 0.14) : 0
                active: !glassLogo.hasPicon
                sourceComponent: NameLogo {
                    name: card.modelData.name || ""
                    tint: glassLogo.nameColor(card.modelData.name || "")
                }
            }
            ProgressLine {
                id: insideProgress
                visible: card.plain && card.hasGuide
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: Tokens.spaceS
                height: 6
                value: card.progress(card.programme)
                fill: Tokens.textPrimary
            }
        }
    }

    Component {
        id: logoFace
        ChannelLogo {
            radius: Tokens.radiusM
            coloured: true
            homeFinish: true
            name: card.modelData.name || ""
            picon: card.modelData.picon || ""
            textSize: card.big ? Tokens.textSubtitle : Tokens.textLabel
        }
    }

    Component {
        id: titleFace
        Item {
            id: face
            readonly property int margin: card.big ? Tokens.spaceM : Tokens.spaceS
            // The logo's room: above the programme, or the whole tile without guide data
            readonly property int logoHeight: card.hasGuide ? face.height - Math.round(face.height * 0.37) : face.height
            readonly property bool playing: {
                const iptv = Backend.iptvPlaying
                const iptvOn = iptv.state === "playing"
                return card.iptv ? iptvOn && iptv.account === card.modelData.account && iptv.key === card.modelData.key
                                 : !iptvOn && card.modelData.ref === Backend.currentRef
            }
            BacklitPlate {
                anchors.fill: parent
                tint: topLogo.nameColor(card.modelData.name || "")
                radius: Tokens.radiusM
            }
            ChannelLogo {
                id: topLogo
                bare: true
                plainOnly: true
                visible: hasPicon
                anchors.horizontalCenter: parent.horizontalCenter
                y: Math.round(face.logoHeight * (card.hasGuide ? 0.17 : 0.24))
                width: Math.round(parent.width * 0.66)
                height: face.logoHeight - y - Math.round(face.logoHeight * (card.hasGuide ? 0.05 : 0.24))
                name: card.modelData.name || ""
                picon: card.modelData.picon || ""
            }
            Loader {
                width: parent.width
                height: face.logoHeight
                active: !topLogo.hasPicon
                sourceComponent: NameLogo {
                    name: card.modelData.name || ""
                    tint: topLogo.nameColor(card.modelData.name || "")
                }
            }
            // Darker towards the bottom, so the title reads on every colour
            Rectangle {
                anchors.fill: parent
                visible: card.hasGuide
                radius: Tokens.radiusM
                gradient: Gradient {
                    GradientStop { position: 0.36; color: Tokens.withAlpha(Tokens.background, 0) }
                    GradientStop { position: 0.72; color: Tokens.withAlpha(Tokens.background, 0.62) }
                    GradientStop { position: 1; color: Tokens.withAlpha(Tokens.background, 0.86) }
                }
            }
            Rectangle {
                objectName: "homeTilePlaying"
                visible: face.playing
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.margins: Tokens.spaceS
                width: 14
                height: 14
                radius: 7
                color: Tokens.warn
            }
            Text {
                objectName: "homeTileTitle"
                visible: card.hasGuide
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: face.margin
                anchors.bottom: insideLine.top
                anchors.bottomMargin: Tokens.spaceXS
                horizontalAlignment: Text.AlignLeft
                text: card.programme.title || card.modelData.name || ""
                textFormat: Text.PlainText
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: card.big ? Tokens.textLabel : Tokens.textBody
                font.weight: Tokens.weightMedium
                elide: Text.ElideRight
            }
            ProgressLine {
                id: insideLine
                visible: card.hasGuide
                anchors.left: parent.left
                anchors.right: leftText.visible ? leftText.left : parent.right
                anchors.leftMargin: face.margin
                anchors.rightMargin: leftText.visible ? Tokens.spaceS : face.margin
                anchors.bottom: parent.bottom
                anchors.bottomMargin: face.margin
                height: 6
                value: card.progress(card.programme)
                fill: Tokens.warn
            }
            Text {
                id: leftText
                visible: card.focused && card.hasGuide && card.programme.end > card.now
                anchors.right: parent.right
                anchors.rightMargin: face.margin
                anchors.verticalCenter: insideLine.verticalCenter
                text: visible ? qsTr("%1 min").arg(Math.ceil((card.programme.end - card.now) / 60)) : ""
                color: Tokens.warn
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                font.weight: Tokens.weightMedium
            }
        }
    }

    Component {
        id: piconFace
        Item {
            BacklitPlate {
                anchors.fill: parent
                tint: logo.nameColor(card.modelData.name || "")
                radius: Tokens.radiusM
            }
            ChannelLogo {
                id: logo
                objectName: "homeTilePicon"   // the tour checks the mirroring
                anchors.left: parent.left
                anchors.leftMargin: Tokens.spaceS
                anchors.verticalCenter: parent.verticalCenter
                width: parent.height - 2 * Tokens.spaceS
                height: width
                radius: Tokens.radiusS
                coloured: true
                darkSquare: true
                name: card.modelData.name || ""
                picon: card.modelData.picon || ""
                textSize: card.big ? Tokens.textSubtitle : Tokens.textLabel
            }
            Item {
                anchors.left: logo.right
                anchors.leftMargin: Tokens.spaceS
                anchors.right: parent.right
                anchors.rightMargin: Tokens.spaceS
                anchors.verticalCenter: parent.verticalCenter
                height: nameLine.height + Tokens.spaceXS + programmeLine.height
                        + (insideBar.visible ? Tokens.spaceS + insideBar.height : 0)

                Text {
                    id: nameLine
                    objectName: "homeTileName"
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    horizontalAlignment: Text.AlignLeft
                    text: card.modelData.name || ""
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: card.big ? Tokens.textLabel : Tokens.textBody
                    font.weight: Tokens.weightBold
                    elide: Text.ElideRight
                }
                // The programme on now; without guide data a quiet line that says so
                Text {
                    id: programmeLine
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: nameLine.bottom
                    anchors.topMargin: Tokens.spaceXS
                    horizontalAlignment: Text.AlignLeft
                    text: card.hasGuide && card.programme.title ? card.programme.title : qsTr("No guide information")
                    color: card.hasGuide ? Tokens.textPrimary : Tokens.textSecondary
                    opacity: card.hasGuide ? 0.9 : 1
                    font.family: Tokens.fontFamily
                    font.pixelSize: card.big ? Tokens.textBody : Tokens.textSmall
                    elide: Text.ElideRight
                }
                ProgressLine {
                    id: insideBar
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: programmeLine.bottom
                    anchors.topMargin: Tokens.spaceS
                    height: 6
                    visible: card.hasGuide
                    value: card.progress(card.programme)
                    fill: Tokens.textPrimary
                }
            }
        }
    }

    ProgressLine {
        id: bar
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: art.bottom
        anchors.topMargin: Tokens.spaceXS
        height: 6
        visible: !card.inside && !card.plain && card.hasGuide
        value: card.progress(card.programme)
        fill: Tokens.textPrimary
    }

    // The programme on now; without guide data the channel's name (a picon may not say it)
    Text {
        id: titleLine
        visible: !card.inside
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: card.plain ? art.bottom : bar.bottom
        anchors.topMargin: Tokens.spaceXS
        horizontalAlignment: Text.AlignLeft
        text: card.hasGuide && card.programme.title ? card.programme.title : (card.modelData.name || "")
        color: card.hasGuide ? Tokens.textPrimary : Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: card.big ? Tokens.textBody : Tokens.textSmall
        font.weight: card.hasGuide ? Tokens.weightMedium : Tokens.weightRegular
        elide: Text.ElideRight
    }
}
