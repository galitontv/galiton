import QtQuick
import QtQuick.Effects
import NoNameOS

// One logo tile for every channel, the same frame everywhere (Home, Channel list,
// Infobar, Guide). The user's own picon fits inside it; the "logoStyle" setting
// draws it as it is, all white, on a light plate or on a dark square. A channel without a picon
// gets a tile made from its name, coloured from the name, so no tile is ever empty.
// No logos are bundled: picons come from the user's own box.
Rectangle {
    id: tile

    property string name
    property string picon        // "" = none
    property int textSize: Tokens.textSmall
    // Home's tiles (DECISIONS "Home rows"): the name colour stays behind a picon too ("light plate" still wins)
    property bool coloured: false
    // Only Home opts in (style D "Backlit", owner 30 Nov): the picon sits straight on a dark plate lit from
    // below in the channel's colour (BacklitPlate), bigger, never on the light plate; the Guide, channel
    // list and infobar keep their own plates and the "Channel logos" setting.
    property bool homeFinish: false
    // Infobars (owner 3 Dec): a real picon sits straight on the bar, no tile behind it; the tile made
    // from the name stays. The "light plate" setting still draws its plate.
    property bool bare: false
    readonly property bool noTile: homeFinish || (bare && hasPicon && logoStyle !== "plate" && logoStyle !== "dark" && logoStyle !== "graphite" && logoStyle !== "terracotta")
    // A real picon on a soft see-through dark square (DECISIONS "Home channel tiles with the picon on the left",
    // decision 1): white logos stay readable on any colour. The "Channel logos" choice "dark" asks for it; Home's
    // picon-on-the-left tiles always use it (Home does not follow that setting). A channel without a picon keeps
    // the tile made from its name. (Not named on…: QML takes such names for signal handlers.)
    property bool darkSquare: false
    readonly property bool squareBehind: hasPicon && !homeFinish && (darkSquare || logoStyle === "dark")

    // The Broadcast infobar draws the picon on its own dark bar whatever "Channel logos" says (owner, 8 Dec):
    // a white logo on a light plate cannot be read.
    property bool plainOnly: false
    readonly property string logoStyle: plainOnly ? "plain" : (Settings.revision < 0 ? (Settings.value("logoStyle", "plain")) : (Settings.value("logoStyle", "plain")))
    property int imageStatus: Image.Null
    readonly property bool hasPicon: picon !== "" && imageStatus !== Image.Error
    // "All white" needs the graphics chip; the software drawing shows the picon as it is.
    // (GraphicsInfo is only asked for in that style: it costs something on every tile.)
    // "On a graphite card": the picon on the same mid-grey card as the Broadcast infobar; "On a terracotta card":
    // Slate's picon card (owner, 8 Dec)
    readonly property bool terraCard: hasPicon && !homeFinish && !darkSquare && logoStyle === "terracotta"
    readonly property bool graphiteCard: (hasPicon && !homeFinish && !darkSquare && logoStyle === "graphite") || terraCard
    readonly property bool whiteLogo: hasPicon && !darkSquare && logoStyle === "white" && GraphicsInfo.api !== GraphicsInfo.Software

    radius: Tokens.radiusS
    color: squareBehind ? Tokens.logoDarkSquare
         : noTile ? "transparent"
         : hasPicon ? (logoStyle === "plate" ? Tokens.logoPlate : coloured ? nameColor(name) : Tokens.surface2) : nameColor(name)
    border.width: noTile || squareBehind ? 0 : 1
    border.color: Tokens.line
    clip: true
    gradient: terraCard ? terraGradient : graphiteCard ? cardGradient : null
    property Gradient cardGradient: Gradient {
        GradientStop { position: 0; color: Tokens.logoCardTop }
        GradientStop { position: 0.52; color: Tokens.logoCardMiddle }
        GradientStop { position: 1; color: Tokens.logoCardBottom }
    }
    property Gradient terraGradient: Gradient {
        GradientStop { position: 0; color: Tokens.logoTerraTop }
        GradientStop { position: 0.52; color: Tokens.logoTerraMiddle }
        GradientStop { position: 1; color: Tokens.logoTerraBottom }
    }
    Rectangle {   // graphite card: thin highlight on the top edge
        visible: tile.graphiteCard
        x: tile.radius + 2
        y: 1
        width: tile.width - 2 * x
        height: 1
        color: Qt.rgba(Tokens.textPrimary.r, Tokens.textPrimary.g, Tokens.textPrimary.b, 0.35)
    }

    Loader {
        anchors.fill: parent
        active: tile.homeFinish
        sourceComponent: BacklitPlate {
            tint: tile.nameColor(tile.name)
            radius: tile.radius
        }
    }

    // Same name, same colour: a small hash of the name picks from the skin's list
    function nameColor(text) {
        let h = 0
        for (let i = 0; i < text.length; ++i)
            h = (h * 31 + text.charCodeAt(i)) % 100003
        const colors = Tokens.logoColors
        return colors[h % colors.length]
    }

    // The name without quality marks; very long names shrink to their first letters
    function shortName(text) {
        let s = text.replace(/\s+(UHD|FHD|HD|SD|4K)$/i, "").trim()
        if (s.length <= 16)
            return s
        const words = s.split(/\s+/).filter(w => w.length > 0)
        // Arabic has no capitals to make initials from: keep the first two words
        if (/[؀-ۿ]/.test(s))
            return words.slice(0, 2).join(" ")
        return words.slice(0, 3).map(w => w[0].toUpperCase()).join("")
    }

    // Each part is built only when it shows: lists build many tiles while scrolling, and the
    // name text (fitted to the tile) and the effect were the costliest parts on the box.
    Loader {
        id: image
        anchors.fill: parent
        anchors.topMargin: tile.bare && tile.noTile ? 0 : Math.round(tile.height * (tile.homeFinish ? 0.2 : 0.12))
        anchors.bottomMargin: anchors.topMargin
        anchors.leftMargin: tile.homeFinish ? Math.round(tile.width * 0.14) : anchors.topMargin
        anchors.rightMargin: anchors.leftMargin
        active: tile.picon !== ""
        onActiveChanged: if (!active) tile.imageStatus = Image.Null
        sourceComponent: Image {
            visible: !tile.whiteLogo
            source: tile.picon
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true
            sourceSize.height: tile.height
            onStatusChanged: tile.imageStatus = status
            Component.onCompleted: tile.imageStatus = status
        }
    }
    Loader {
        anchors.fill: image
        active: tile.whiteLogo
        sourceComponent: MultiEffect {
            source: image.item
            brightness: 1.0
            colorization: 1.0
            colorizationColor: Tokens.textPrimary
        }
    }
    // Font size for the name, worked out once from its length: Qt's "fit" mode lays the text out
    // again and again to find the size, which was the biggest cost of a list row on the box.
    // 0.62 is about the average letter width of Readex Pro Bold for its size.
    function fitSize(text, width, height) {
        const words = text.split(/\s+/)
        const longest = words.reduce((m, w) => Math.max(m, w.length), 1)
        const n = Math.max(1, text.length)
        const oneLine = Math.min(width / (0.62 * n), height / 1.3)
        const twoLines = words.length > 1 ? Math.min(width / (0.62 * Math.max(longest, Math.ceil(n / 2))), height / 2.6) : 0
        return Math.max(14, Math.min(textSize, Math.floor(Math.max(oneLine, twoLines))))
    }
    // Home's classic tiles: the name as a logo instead (NameLogo)
    Loader {
        anchors.fill: parent
        active: tile.homeFinish && !tile.hasPicon
        sourceComponent: NameLogo {
            name: tile.name
            tint: tile.nameColor(tile.name)
        }
    }
    Text {
        id: nameText
        readonly property string shown: tile.hasPicon || tile.homeFinish ? "" : tile.shortName(tile.name)
        anchors.fill: parent
        anchors.margins: Tokens.spaceXS
        visible: !tile.hasPicon && !tile.homeFinish
        text: shown
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: shown ? tile.fitSize(shown, width, height) : tile.textSize
        font.weight: Tokens.weightBold
        wrapMode: Text.WordWrap
        maximumLineCount: 2
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
}
