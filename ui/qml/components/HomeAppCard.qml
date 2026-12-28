import QtQuick
import NoNameOS

// An app tile for Home's Apps row (DECISIONS "Apps screens redesign": the apps added to Home from the Apps
// screen's Options). Same sizes and heights as ChannelCard, so the Apps row lines up with the channel rows:
// small (two rows) and big (one row); the row gives the height (HomeRow.tileHeight). The name sits under the
// tile, centred. flat: the "Flat launcher" style (DECISIONS "Home channel tiles with the picon on the left",
// decision 5): one flat colour, small corners, a larger plugin logo, a little more lift. Used as a delegate.
// app: an AppsModel row ({ key, kind "ours"/"plugin", name, icon, colorHash, ... }), read by index from the
// row's list (HomeRow), so a move only changes which app a tile shows. moving: hold OK is moving this app.
Item {
    id: card
    required property int index
    property var app: ({})
    property bool big: false
    property bool moving: false
    property bool flat: false
    // The Broadcast infobar's liquid glass card (FocusShine.GlassCard) behind the logo (owner, 13 Dec)
    property bool glassEdge: false
    property bool darkTile: false   // with glowEdge: the "Dark" style
    property bool glowEdge: false   // "Colour glass": no edge light
    property bool fullArt: false   // "Full picture": the finished tile (AppFace)
    property bool plain: false     // with fullArt, "Plain colours": quiet tiles as on the Apps screen, no edge light
    property bool symbolOnly: false   // IPTV and Box health: the symbol without the name (it is under the tile)
    readonly property int tileWidth: big ? 400 : 240
    property int tileHeight: big ? 180 : 108
    readonly property int liftRoom: Tokens.spaceS
    readonly property bool focused: ListView.isCurrentItem && ListView.view.activeFocus
    z: focused ? 1 : 0   // the moving arrows sit over the next tile, not under it
    width: tileWidth
    height: liftRoom + tileHeight + Tokens.spaceXS + 6 + Tokens.spaceXS + nameLine.height

    Focusable {
        id: art
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.topMargin: card.liftRoom
        width: card.tileWidth
        height: card.tileHeight
        radius: card.flat ? Tokens.radiusS : Tokens.radiusM
        focusScale: card.flat && !card.big ? 1.10 : 1.06   // big tiles: 10 % would reach the next tile
        focused: card.focused
        ringColor: card.moving ? Tokens.accentHi : Tokens.focusRing

        AppFace {
            anchors.fill: parent
            homeFinish: true
            glassCard: card.glassEdge
            glowCard: card.glowEdge
            darkCard: card.darkTile
            fullArt: card.fullArt
            quiet: card.plain
            symbolOnly: card.symbolOnly
            lit: card.focused
            plateLook: card.flat ? "flat" : ""
            largeLogo: card.flat
            radius: card.flat ? Tokens.radiusS : Tokens.radiusM
            iconSize: card.flat ? (card.big ? 96 : 64) : (card.big ? 72 : 44)
            item: ({ kind: card.app.kind === "ours" ? "app" : "plugin", title: card.app.name || "",
                     icon: card.app.icon || "", tone: card.app.tone || "",
                     image: card.app.icon && card.app.kind === "plugin" ? card.app.icon : "",
                     tint: card.app.tint || "", tile: card.app.tile || "",
                     logo: card.app.logo || "", glow: card.app.glow || "" })
            colorIndex: card.app.colorHash || 0
        }
        // Classic: the liquid glass edge light over the tile (owner, 13 Dec); calmer on the dark backlit tiles
        Loader {
            anchors.fill: parent
            active: !card.glassEdge && !card.glowEdge && !card.flat && !card.plain
            sourceComponent: Component {
                FocusShine.GlassRim { radius: Tokens.radiusM; calm: Tokens.homeTileLook === "backlit" }
            }
        }
        FocusShine {
            anchors.fill: parent
            radius: card.flat ? Tokens.radiusS : Tokens.radiusM
            active: card.focused
        }
        // Moving: arrows on both sides show it can go left and right (never mirrored: they point at the
        // screen's sides)
        Text {
            visible: card.moving
            anchors.right: parent.left
            anchors.rightMargin: Tokens.spaceXS
            anchors.verticalCenter: parent.verticalCenter
            LayoutMirroring.enabled: false
            text: "‹"
            color: Tokens.accentHi
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textHeading
            font.weight: Tokens.weightBold
        }
        Text {
            visible: card.moving
            anchors.left: parent.right
            anchors.leftMargin: Tokens.spaceXS
            anchors.verticalCenter: parent.verticalCenter
            LayoutMirroring.enabled: false
            text: "›"
            color: Tokens.accentHi
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textHeading
            font.weight: Tokens.weightBold
        }
    }

    Text {
        id: nameLine
        objectName: "homeAppName"   // the tour checks it is centred
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: art.bottom
        anchors.topMargin: Tokens.spaceXS + 6 + Tokens.spaceXS
        horizontalAlignment: Text.AlignHCenter   // centred in both styles (owner, 5 Dec)
        text: card.app.name || ""
        color: card.focused ? Tokens.textPrimary : Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: card.big ? Tokens.textBody : Tokens.textSmall
        font.weight: Tokens.weightMedium
        elide: Text.ElideRight
    }
}
