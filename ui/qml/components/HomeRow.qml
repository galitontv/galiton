import QtQuick
import NoNameOS

// One row on Home (DECISIONS "Home rows"): a title, then channel tiles (ChannelCard) or app tiles (HomeAppCard), or a
// short message in their place when the row is empty or still loading. The height never depends on
// the channels, so Home does not jump while they load. "big" = the single-row size.
Item {
    id: block

    property string title
    property var cards: []
    property string message
    property bool big: false
    // The Apps row: app tiles (HomeAppCard) instead of channel tiles
    property bool apps: false
    // Left past the first tile reaches Home's side menu (FocusRow.passEdges)
    property bool passEdges: false
    // Apps row: hold OK moves the tile in focus (FocusRow.holdToMove); hint = a short line after the title
    property bool holdToMove: false
    property string hint
    property real now: Date.now() / 1000
    // The tiles' row: Home moves the focus to it and reads its currentIndex
    readonly property alias row: list
    readonly property bool hasCards: cards.length > 0

    signal activated(int index)
    signal moveRequested(int from, int to)
    signal dropped()

    FontMetrics {
        id: lineMetrics
        font.family: Tokens.fontFamily
        font.pixelSize: block.big ? Tokens.textBody : Tokens.textSmall
    }
    // Home's tile styles, per profile (DECISIONS "Home channel tiles with the picon on the left"): channel tiles
    // "classic" (picon or name on the coloured tile, programme under it) or "picon" (picon on the left, name,
    // programme and progress inside the tile); app tiles "classic" or "flat" (Flat launcher)
    readonly property bool piconLeft: (Settings.revision >= 0 ? Settings.value("homeChannelTiles", "classic") : "classic") === "picon"
    readonly property bool flatApps: (Settings.revision >= 0 ? Settings.value("homeAppTiles", "classic") : "classic") === "flat"
    // "Title inside" (owner, 26 Dec): a larger 16:9 tile with the programme and its progress in it; our own apps
    // show their symbol alone then, their name is under the tile
    readonly property bool titleInside: (Settings.revision >= 0 ? Settings.value("homeChannelTiles", "classic") : "classic") === "title"
    // "Liquid glass" (owner, 13 Dec): the Broadcast infobar's glass card (FocusShine.GlassCard) behind logos and picons
    readonly property bool glassChannels: (Settings.revision >= 0 ? Settings.value("homeChannelTiles", "classic") : "classic") === "glass"
    readonly property bool glassApps: (Settings.revision >= 0 ? Settings.value("homeAppTiles", "classic") : "classic") === "glass"
    // "Colour glass" (owner, 22 Dec)
    readonly property bool glowChannels: (Settings.revision >= 0 ? Settings.value("homeChannelTiles", "classic") : "classic") === "glow"
    readonly property bool glowApps: (Settings.revision >= 0 ? Settings.value("homeAppTiles", "classic") : "classic") === "glow"
    readonly property bool darkChannels: (Settings.revision >= 0 ? Settings.value("homeChannelTiles", "classic") : "classic") === "dark"
    readonly property bool darkApps: (Settings.revision >= 0 ? Settings.value("homeAppTiles", "classic") : "classic") === "dark"
    // "Full picture" (owner, 22 Dec): the finished tiles, as the Apps screen always shows them
    readonly property bool fullApps: (Settings.revision >= 0 ? Settings.value("homeAppTiles", "classic") : "classic") === "art"
    // "Plain colours" (owner, 26 Dec): the Apps screen's tiles, the selected one in a stronger colour; channels
    // get the same calm colour under their picon or name
    readonly property bool plainChannels: (Settings.revision >= 0 ? Settings.value("homeChannelTiles", "classic") : "classic") === "plain"
    readonly property bool plainApps: (Settings.revision >= 0 ? Settings.value("homeAppTiles", "classic") : "classic") === "plain"
    // Channel and app tiles always share one height (owner, 5 Dec): taller with the picon-on-the-left tiles,
    // which hold their text inside; those are also wider. Only the "Title inside" tiles leave the app tiles as they are
    readonly property int tileHeight: !apps && titleInside ? (big ? 236 : 168) : piconLeft ? (big ? 210 : 136) : (big ? 180 : 108)
    readonly property int tileWidth: !apps && titleInside ? (big ? 420 : 300) : !apps && piconLeft ? (big ? 560 : 400) : (big ? 400 : 240)
    // Progress line (inside the tile with "Plain colours") and one line of text under a tile (app names, classic channel tiles)
    readonly property int lineRoom: (!apps && plainChannels ? 0 : Tokens.spaceXS + 6) + Tokens.spaceXS + Math.ceil(lineMetrics.height)
    // Same sum as the cards' heights, worked out without a card (the row may be empty)
    readonly property int rowHeight: Tokens.spaceS + tileHeight + (apps || !(piconLeft || titleInside) ? lineRoom : 0)
    height: heading.height + Tokens.spaceXS + rowHeight

    Text {
        id: heading
        anchors.left: parent.left
        anchors.top: parent.top
        text: block.title
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: block.big ? Tokens.textSubtitle : Tokens.textLabel
        font.weight: Tokens.weightMedium
    }
    Text {
        anchors.left: heading.right
        anchors.leftMargin: Tokens.spaceM
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.baseline: heading.baseline
        visible: block.hint !== ""
        horizontalAlignment: Text.AlignLeft
        elide: Text.ElideRight
        text: block.hint
        color: list.moving ? Tokens.accentHi : Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSmall
    }

    // The row runs to the screen edge on the far side, like Design v2
    FocusRow {
        id: list
        passEdges: block.passEdges
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: heading.bottom
        anchors.topMargin: Tokens.spaceXS
        height: block.rowHeight
        visible: block.hasCards
        spacing: Tokens.spaceM
        preferredHighlightBegin: 0
        preferredHighlightEnd: width - block.tileWidth - Tokens.spaceM
        highlightRangeMode: ListView.StrictlyEnforceRange
        // Apps: a number model, so moving an app keeps every tile (each reads its app by index) and only
        // their contents change; channels: the list itself
        model: block.apps ? block.cards.length : block.cards
        delegate: block.apps ? appCard : channelCard
        holdToMove: block.holdToMove
        onActivated: (index) => block.activated(index)
        onMoveRequested: (from, to) => block.moveRequested(from, to)
        onDropped: block.dropped()
    }
    Component {
        id: channelCard
        ChannelCard {
            glassEdge: block.glassChannels
            glowEdge: block.glowChannels || block.darkChannels
            darkTile: block.darkChannels
            plain: block.plainChannels
            now: block.now
            big: block.big
            piconLeft: block.piconLeft
            titleInside: block.titleInside
            tileWidth: block.tileWidth
            tileHeight: block.tileHeight
        }
    }
    Component {
        id: appCard
        HomeAppCard {
            glassEdge: block.glassApps
            glowEdge: block.glowApps || block.darkApps
            darkTile: block.darkApps
            fullArt: block.fullApps || block.plainApps
            plain: block.plainApps
            big: block.big
            flat: block.flatApps
            symbolOnly: block.titleInside
            tileHeight: block.tileHeight
            app: block.cards[index] || ({})
            moving: focused && list.moving
        }
    }

    // Explicit AlignLeft is mirrored in Arabic
    Text {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: heading.bottom
        anchors.topMargin: Tokens.spaceXS + Tokens.spaceS
        visible: !block.hasCards
        horizontalAlignment: Text.AlignLeft
        wrapMode: Text.WordWrap
        maximumLineCount: 2
        elide: Text.ElideRight
        text: block.message
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: block.big ? Tokens.textLabel : Tokens.textBody
    }
}
