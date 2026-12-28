import QtQuick
import NoNameOS

// The picture of an app tile (Apps screen, its Options sidebar, Home's Apps row; DECISIONS "Apps screens
// redesign"): our app's line icon on its colour, the plugin's own icon (from the user's box, decoded once at
// at most 176 x 88, the size AppIconImages already made), the plugin's name on a colour picked from the name when
// it has no usable icon, or an icon for modules and skins. Nothing here animates.
// Plugin cards (owner, 29 Nov: hide the stock logos' look): tinted glass in the logo's own colour (tint, from
// AppIconImages), the logo a little smaller, then still light layers on top (gloss on the upper half, a soft
// diagonal streak, a darker lower edge). No blur, no shader: a few gradient rectangles drawn once.
// Plugin tile pack (DECISIONS "Plugin tile pictures: one pack"): "Full picture" (fullArt) shows the finished tile;
// every other style shows the pack's logo on its own card. A plugin the pack does not know: with fullArt a drawn
// background in its colour under its own logo or name, else its own logo or name as before.
// item: { kind: "app" | "plugin" | "module" | "skin" | "infobar", title, icon, tone ("teal" or accent), image, tint,
//         tile, logo, glow (the pack's two pictures and colour, "" = none; an infobar's tile is its colours) }
// colorIndex: the name colour's index into Tokens.logoColors (the caller's AppsModel picks it)
Rectangle {
    id: face
    property var item: ({})
    property int iconSize: 56
    property int colorIndex: 0
    // Home-only finish; the Apps grid, details and Options keep their approved styling.
    property bool homeFinish: false
    // Home's "Flat launcher" app tiles (DECISIONS "Home channel tiles with the picon on the left", decision 5):
    // the plate's look ("" = the skin's Home look) and a plugin logo a little larger than usual
    property string plateLook: ""
    property bool largeLogo: false
    // Home (owner, 13 Dec): the Broadcast infobar's liquid glass card (FocusShine.GlassCard) instead of the backlit plate
    property bool glassCard: false
    // "Colour glass" (owner, 22 Dec): FocusShine.GlowCard instead
    property bool glowCard: false
    property bool lit: false   // the selected tile
    property bool darkCard: false   // "Dark": the GlowCard on near-black
    // "Full picture" (owner, 22 Dec): the finished tile, background and logo in one
    property bool fullArt: false
    // Apps screen (owner, 26 Dec; docs/mockups/apps-calm-tiles-a.png): with fullArt, plain, muted tiles in the
    // app's colour under their own logo instead of the finished picture; the selected tile (lit) only gets a stronger
    // colour, as Home's channels do (owner: no finished picture in focus).
    // A plugin whose picture is all there is (Dream-Explorer's photo) keeps it, a little darker while not selected.
    property bool quiet: false
    readonly property bool hushed: quiet && full
    // The Apps screen's "Calm" style (owner's reference picture, 27 Dec), with quiet: every tile the same clear glass, the colour is only in the
    // logo; the selected one is dark (its light: Apps.qml). The name stands in the tile, never under it.
    property bool clearGlass: false
    readonly property bool iconAndName: clearGlass && hushed && item.kind === "plugin" && !item.logo && !photo
                                        && !!item.image && pic.status !== Image.Error
    readonly property bool photo: finished && !item.logo
    // One plain colour, equally bright on every tile (owner, 26 Dec: no gradient, brighter): only the hue is the app's
    readonly property color quietColour: Qt.hsla(Math.max(0, hint.hslHue), Math.min(hint.hslSaturation, lit ? 0.5 : 0.36), lit ? 0.38 : 0.3, 1)
    readonly property color hint: artwork ? (item.icon === "health" ? Tokens.ok : Tokens.accent) : glowColour
    // The glow's colour: the pack's, else the plugin's logo's, else its name's
    readonly property color glowColour: artwork ? litColour : item.glow ? item.glow
                                      : item.tint ? item.tint : Tokens.logoColors[colorIndex % Tokens.logoColors.length]
    // The box the plugin logo is sized in (0 x 0 = this tile). The Apps grid's narrower plugin tiles pass
    // Home's tile size, so the logo is exactly as big as on Home's Apps row (owner, 8 Dec)
    property size logoArea: Qt.size(0, 0)
    readonly property real areaWidth: logoArea.width > 0 ? logoArea.width : width
    readonly property real areaHeight: logoArea.height > 0 ? logoArea.height : height

    // Full picture: the whole tile is a picture, nothing of the card is drawn. "finished": the pack's own tile,
    // with its logo in it; else a background (our apps', or the automatic one) under the logo or name
    readonly property bool full: fullArt && (item.kind === "plugin" || artwork)
    readonly property bool finished: full && item.kind === "plugin" && !!item.tile && tileArt.status !== Image.Error
    // The pack's logo in every other style
    readonly property bool packLogo: item.kind === "plugin" && (!full || hushed) && !!item.logo && logoArt.status !== Image.Error
    // Pictures are cut to the tile's shape once, at the screen's own pixels (AppIconImages)
    function shaped(url, w, h, corner) {
        const dpr = Screen.devicePixelRatio || 1
        return url && w > 0 && h > 0 ? url + "/" + Math.round(w * dpr) + "x" + Math.round(h * dpr) + "/" + Math.round(corner * dpr) : ""
    }
    // The automatic background's colour, as the picture store wants it ("rrggbb")
    readonly property string autoColour: String(glowColour).slice(-6)
    property bool symbolOnly: false   // their symbol alone (Home, "Title inside" tiles)
    // Our apps (IPTV, Box health) have their own artwork (AppArt), which draws its own background
    readonly property bool artwork: item.kind === "app" && (item.icon === "iptv" || item.icon === "health")
    // A plugin card: glass background and the light layers (with or without its own logo)
    readonly property bool glass: item.kind === "plugin" && !full
    // An infobar style: drawn like an app tile in its own colours (manifest "tile"), else a colour from its name
    readonly property bool infobar: item.kind === "infobar"
    readonly property bool slateTile: infobar && item.key === "slate"
    // The store's tile picture (catalog, made on our PC): it replaces the drawn tile; the badge stays on top
    readonly property bool infobarPicture: infobar && !!item.image && tilePicture.status === Image.Ready
    readonly property color infobarAccent: infobar && item.tile && item.tile.accent ? item.tile.accent : Tokens.accentHi
    readonly property color plain: infobar ? (item.tile && item.tile.background ? item.tile.background
                                                                                 : Tokens.logoColors[colorIndex % Tokens.logoColors.length])
                                 : item.kind === "plugin" && !pic.visible ? Tokens.logoColors[colorIndex % Tokens.logoColors.length]
                                 : item.tint ? item.tint : Tokens.surface2
    // Home (style D "Backlit"): the colour the plate is lit with. A plugin's logo tint is a deep shade
    // (AppIconImages::tintOf), so it is lifted to the brightness of the name colours.
    readonly property color litColour: artwork ? (item.icon === "health" ? Qt.darker(Tokens.ok, 1.8) : Qt.darker(Tokens.accent, 1.25))
                                     : packLogo && item.glow ? item.glow
                                     : item.kind === "plugin" && pic.visible && item.tint ? Qt.lighter(item.tint, 1.6)
                                     : item.kind === "plugin" ? plain : Tokens.accent
    // Backlit tiles (Midnight, owner 13 Dec): an app's light as strong as the channels' (their name colours'
    // average lightness), only its hue its own,
    // and as muted (their average saturation too; owner: app tiles looked brighter)
    function channelAverage(part) {
        const list = Tokens.logoColors
        let sum = 0
        for (let i = 0; i < list.length; ++i)
            sum += Qt.color(list[i])[part]
        return list.length ? sum / list.length : 0.3
    }
    readonly property real channelLightness: channelAverage("hslLightness")
    readonly property real channelSaturation: channelAverage("hslSaturation")
    readonly property bool backlitLook: plateLook === "" && Tokens.homeTileLook === "backlit"
    readonly property color backlight: backlitLook ? Qt.hsla(litColour.hslHue, Math.min(litColour.hslSaturation, channelSaturation),
                                                             channelLightness, 1) : litColour

    radius: Tokens.radiusL
    color: artwork || homeFinish || full ? "transparent"
         : item.kind === "app" ? Tokens.accent
         : plain
    // Glass: lighter at the top, deeper at the bottom (a plain colour for modules and skins)
    gradient: (glass || infobar) && !homeFinish ? glassGradient : null
    Gradient {
        id: glassGradient
        GradientStop { position: 0; color: Qt.lighter(face.plain, 1.35) }
        GradientStop { position: 1; color: Qt.darker(face.plain, 1.35) }
    }
    border.width: item.kind === "app" || homeFinish || full ? 0 : 1
    border.color: Tokens.line
    clip: true

    Loader {
        anchors.fill: parent
        active: face.homeFinish && !face.glassCard && !face.glowCard && !face.full
        sourceComponent: BacklitPlate {
            lit: !face.backlitLook   // Midnight: app tiles without the light from below (owner, 13 Dec)
            tint: face.backlight
            radius: face.radius
            look: face.plateLook !== "" ? face.plateLook : Tokens.homeTileLook
        }
    }

    Loader {
        anchors.fill: parent
        active: face.homeFinish && face.glassCard && !face.full
        sourceComponent: FocusShine.GlassCard { radius: face.radius }
    }
    Loader {
        anchors.fill: parent
        active: face.homeFinish && face.glowCard && !face.full
        sourceComponent: FocusShine.GlowCard { radius: face.radius; tone: face.glowColour; dark: face.darkCard; lit: face.lit }
    }

    // Full picture. Decoded in the picture store's memory: shown with the tile, not a moment later
    Image {
        id: tileArt
        anchors.fill: parent
        visible: !face.hushed || face.photo
        source: !face.full || (face.quiet && (face.artwork || !!face.item.logo)) ? ""   // quiet: read only when it is shown
              : face.shaped(face.artwork ? "image://appicon/app-" + face.item.icon : face.item.tile || "", face.width, face.height, face.radius)
        asynchronous: false
        cache: true
    }
    // A plugin the pack does not know (or whose tile cannot be read)
    Loader {
        anchors.fill: parent
        active: face.full && face.item.kind === "plugin" && !face.finished
        visible: !face.hushed
        sourceComponent: Image {
            source: face.shaped("image://appicon/auto-" + face.autoColour, face.width, face.height, face.radius)
            asynchronous: false
        }
    }
    // The quiet tile, and the shade over a photo
    Rectangle {
        anchors.fill: parent
        visible: face.hushed
        radius: face.radius
        border.width: 1
        border.color: Tokens.line
        color: face.photo ? Tokens.withAlpha(Tokens.background, face.lit ? 0 : 0.2)
             : face.clearGlass ? (face.lit ? Tokens.withAlpha(Tokens.background, 0.6) : Tokens.withAlpha(Tokens.textPrimary, 0.09))
             : face.quietColour
    }
    // The pack's logo: the same place and size as in the finished tile, larger on "Flat launcher"
    Image {
        id: logoArt
        anchors.centerIn: parent
        width: Math.round(face.width * (face.largeLogo || face.clearGlass ? 1.15 : 1))
        height: face.clearGlass ? Math.round(width * 0.45) : Math.round(face.height * (face.largeLogo ? 1.15 : 1))
        visible: face.packLogo
        source: face.item.kind === "plugin" && (!face.full || face.quiet) ? face.shaped(face.item.logo || "", width, height, 0) : ""
        asynchronous: false
        cache: true
    }

    Image {
        id: pic
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: face.iconAndName ? -face.width * 0.29 : 0   // mirrored by itself in Arabic
        // a little smaller than the tile allows: the glass around it carries the card
        // largeLogo: a bigger share of the tile, but never blown up past 1.3x the decoded logo (it would blur)
        width: face.iconAndName ? face.width * 0.28 : face.largeLogo ? Math.min(sourceSize.width * 1.3, face.areaWidth * 0.66) : Math.min(sourceSize.width, face.areaWidth * 0.64)
        height: face.largeLogo ? Math.min(sourceSize.height * 1.3, face.areaHeight * 0.5) : Math.min(sourceSize.height, face.areaHeight * 0.5)
        visible: face.item.kind === "plugin" && !!face.item.image && status !== Image.Error && !face.finished && !face.packLogo
        source: face.item.kind === "plugin" ? (face.item.image || "") : ""
        sourceSize: Qt.size(176, 88)   // AppIconImages::kBoxWidth/kBoxHeight: never scaled here
        fillMode: Image.PreserveAspectFit
        // Already decoded in the box's memory (AppIconImages): shown with the tile, not a moment later
        // (owner, 14 Dec: tiles did not appear at once on the Zero 4K)
        asynchronous: false
        cache: true
    }
    // ---- Infobar style (owner, 3 Dec): its colours, its name like an app's, an "Infobar" badge ----
    Image {
        id: tilePicture
        anchors.fill: parent
        anchors.margins: 1
        visible: face.infobarPicture
        source: face.infobar ? (face.item.image || "") : ""
        sourceSize: Qt.size(480, 300)
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
    }
    // the accent glows up from the bottom, with a thin line of it along the lower edge
    Rectangle {
        visible: face.infobar && !face.infobarPicture
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: parent.height * 0.6
        radius: face.radius
        gradient: Gradient {
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 1; color: Tokens.withAlpha(face.infobarAccent, 0.42) }
        }
    }
    Rectangle {
        visible: face.infobar && !face.infobarPicture
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: face.radius
        anchors.rightMargin: face.radius
        height: Math.max(3, Math.round(face.height / 40))
        color: face.infobarAccent
    }
    Text {
        visible: face.infobar && !face.infobarPicture
        anchors.fill: parent
        anchors.margins: Tokens.spaceS
        anchors.topMargin: face.width >= 160 ? Tokens.spaceL + Tokens.spaceS : Tokens.spaceS   // below the badge
        text: face.item.title || ""
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: face.iconSize > 40 ? Tokens.textSubtitle : Tokens.textSmall
        font.weight: Tokens.weightSemibold
    }
    Loader {
        anchors.fill: parent
        active: face.slateTile && !face.infobarPicture
        sourceComponent: SlateTileArt {
            base: face.plain
            accent: face.infobarAccent
            title: face.item.title || ""
        }
    }
    Rectangle {
        visible: face.infobar && face.width >= 160
        // The store picture is a fixed logo composition, including its clear badge space.
        LayoutMirroring.enabled: !face.slateTile && Language.rtl
        anchors.left: parent.left
        anchors.leftMargin: face.slateTile ? face.width - width - Tokens.spaceS : Tokens.spaceS
        anchors.top: parent.top
        anchors.topMargin: face.slateTile ? face.height / 3 : Tokens.spaceS
        width: badge.implicitWidth + 2 * (face.slateTile ? Tokens.spaceXS : Tokens.spaceS)
        height: badge.implicitHeight + 6
        radius: height / 2
        color: Qt.rgba(0, 0, 0, 0.35)
        Text {
            id: badge
            anchors.centerIn: parent
            text: qsTr("Infobar")
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            font.weight: Tokens.weightMedium
        }
    }
    // Clear glass: a plugin's own small icon with its name beside it, as the pack's logos
    Text {
        visible: face.iconAndName
        anchors.right: parent.right
        anchors.rightMargin: Tokens.spaceXS
        anchors.verticalCenter: parent.verticalCenter
        width: face.width * 0.52
        height: face.height * 0.7
        text: face.item.title || ""
        horizontalAlignment: Text.AlignLeft
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.WordWrap
        fontSizeMode: Text.Fit   // a long word gets smaller, never cut in two
        minimumPixelSize: 15
        maximumLineCount: 2
        elide: Text.ElideRight
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSmall
        font.weight: Tokens.weightSemibold
    }
    // No usable icon: the name, as the box gives it (not translated)
    Text {
        visible: face.item.kind === "plugin" && !pic.visible && !face.finished && !face.packLogo
        anchors.fill: parent
        anchors.margins: Tokens.spaceS
        text: face.item.title || ""
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: face.iconSize > 40 ? Tokens.textLabel : Tokens.textSmall
        font.weight: Tokens.weightSemibold
    }
    // ---- Light layers over a plugin card (still pictures) ----
    // a soft diagonal streak, away from the rounded corners
    Rectangle {
        visible: face.glass && !face.homeFinish
        x: face.width * 0.18
        y: -face.height * 0.25
        width: face.width * 0.22
        height: face.height * 1.5
        rotation: 24
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 0.5; color: Tokens.withAlpha(Tokens.sheen, 0.09) }
            GradientStop { position: 1; color: "transparent" }
        }
    }
    // gloss on the upper half, and a deeper lower edge
    Rectangle {
        visible: face.glass && !face.homeFinish
        anchors.fill: parent
        radius: face.radius
        gradient: Gradient {
            GradientStop { position: 0; color: Tokens.withAlpha(Tokens.sheen, 0.22) }
            GradientStop { position: 0.46; color: Tokens.withAlpha(Tokens.sheen, 0.04) }
            GradientStop { position: 0.5; color: "transparent" }
            GradientStop { position: 0.82; color: "transparent" }
            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0.22) }
        }
    }
    Loader {
        anchors.fill: parent
        active: face.artwork
        sourceComponent: AppArt {
            kind: face.item.icon
            title: face.symbolOnly ? "" : face.item.title || ""
            symbolSize: face.symbolOnly ? 84 : face.clearGlass ? 76 : 66
            radius: face.radius
            bare: face.homeFinish || face.full   // only the symbol and name, on the plate or the full picture
        }
    }
    Loader {
        anchors.centerIn: parent
        active: (face.item.kind === "app" && !face.artwork) || face.item.kind === "skin" || face.item.kind === "retry"
        sourceComponent: AppIcon {
            width: face.iconSize
            height: face.iconSize
            kind: face.item.kind === "skin" ? "skin" : face.item.kind === "retry" ? "retry" : (face.item.icon || "iptv")
            tone: face.item.kind === "app" ? Tokens.textPrimary : Tokens.accentHi
        }
    }
    // A thin light line along the top edge: the tile reads as a raised plate (static, no effect)
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: face.radius
        anchors.rightMargin: face.radius
        height: 1
        visible: !face.artwork && !face.homeFinish && !face.full   // the artwork and the backlit plate have their own edge
        color: Tokens.withAlpha(Tokens.sheen, face.item.kind === "app" ? 0.22 : 0.10)
    }
    Loader {
        anchors.centerIn: parent
        active: face.item.kind === "module"
        sourceComponent: SettingsIcon {
            width: face.iconSize
            height: face.iconSize
            kind: "external"
            tone: Tokens.accentHi
        }
    }
}
