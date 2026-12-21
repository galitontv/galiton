import QtQuick
import NoNameOS

// An infobar style in Apps (Looks, and the Store), as a banner (DECISIONS "Store infobar banners and details page"): two per
// line. Drawn live at its real size (never a scaled picture, so it stays sharp on the TV): the style's own
// colours, its name and an "Infobar" badge on one side, a small drawing of the bar in the style's shape on the
// other. The style describes it in its banner (manifest, or the store catalog before a download:
// ui/styles/README.md "banner"); without one, the theme's colours. Mirrors for Arabic like the rest of the screen.
// item: an Apps infobar row ({ key, title, detail, tile: { background, accent }, banner: { layout, colours, shows } })
Rectangle {
    id: banner
    property var item: ({})
    property bool inUse: false   // the corner badge (Apps: the style the profile uses)
    // The Store's featured banner (Apps) draws its own words over a bigger banner: no name and badge here,
    // and a bigger drawing (rectangles only, so it stays sharp when grown)
    property bool showWords: true
    property real drawingScale: 1
    // The style's banner colours (checked by the bridge / Styles: all eight #rrggbb, or no banner at all)
    readonly property var colours: item.banner && item.banner.colours ? item.banner.colours : null
    readonly property bool hasColours: !!colours || !!(item.tile && item.tile.background)
    readonly property color base: colours ? colours.background : hasColours ? item.tile.background : Tokens.surface2
    readonly property color accent: colours ? colours.accent : item.tile && item.tile.accent ? item.tile.accent : Tokens.accentHi

    radius: Tokens.radiusL
    clip: true
    gradient: Gradient {
        orientation: Gradient.Horizontal
        GradientStop { position: 0; color: Qt.lighter(banner.base, 1.25) }
        GradientStop { position: 1; color: Qt.darker(banner.base, 1.3) }
    }
    border.width: 1
    border.color: Tokens.withAlpha(banner.accent, 0.45)

    // The accent glows in from the drawing's side (the left one in Arabic)
    Rectangle {
        anchors.fill: parent
        radius: banner.radius
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Language.rtl ? Tokens.withAlpha(banner.accent, 0.38) : "transparent" }
            GradientStop { position: 0.4; color: "transparent" }
            GradientStop { position: 0.6; color: "transparent" }
            GradientStop { position: 1; color: Language.rtl ? "transparent" : Tokens.withAlpha(banner.accent, 0.38) }
        }
    }

    // Name and badge (the one line about it is in the details bar below the grid)
    Column {
        id: words
        visible: banner.showWords
        anchors.left: parent.left
        anchors.leftMargin: Tokens.spaceL
        anchors.right: drawing.left
        anchors.rightMargin: Tokens.spaceM
        anchors.verticalCenter: parent.verticalCenter
        spacing: Tokens.spaceS
        Text {
            id: name
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            text: banner.item.title || ""
            elide: Text.ElideRight
            fontSizeMode: Text.HorizontalFit   // a long name gets smaller before it is cut
            minimumPixelSize: Tokens.textBody
            height: 40
            verticalAlignment: Text.AlignVCenter
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSubtitle
            font.weight: Tokens.weightSemibold
        }
        Rectangle {
            id: pill
            width: badge.implicitWidth + 2 * Tokens.spaceS
            height: badge.implicitHeight + 8
            radius: height / 2
            color: Tokens.withAlpha(banner.accent, 0.22)
            border.width: 1
            border.color: Tokens.withAlpha(banner.accent, 0.7)
            Text {
                id: badge
                anchors.centerIn: parent
                text: qsTranslate("AppFace", "Infobar")   // the tile badge's translation
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                font.weight: Tokens.weightMedium
            }
        }
    }

    // The drawing of the bar, in the style's own shape and colours (an illustration: no logos, no live data).
    // look.layout "cards": a framed bar of four cards (Slate); "fade": no cards, a dark fade with thin
    // dividers (Cinematic). Colours: frame, hot (the warm cards' gradient), cold, soft (a second highlight).
    readonly property string layout: colours ? item.banner.layout : "cards"
    readonly property color frame: colours ? colours.frame : Qt.darker(base, 1.55)
    readonly property color hotFrom: colours ? colours.hotFrom : Qt.lighter(base, 1.45)
    readonly property color hotTo: colours ? colours.hotTo : Qt.lighter(base, 1.2)
    readonly property color cold: colours ? colours.cold : Qt.lighter(base, 1.15)
    readonly property color soft: colours ? colours.soft : accent
    readonly property color mark: colours ? colours.mark : accent
    Item {
        id: drawing
        // Its own mirroring is off (below), so its side is set here: the left one in Arabic
        anchors.right: Language.rtl ? undefined : parent.right
        anchors.left: Language.rtl ? parent.left : undefined
        anchors.rightMargin: Tokens.spaceL
        anchors.leftMargin: Tokens.spaceL
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(600, banner.width * 0.52)
        height: 80
        scale: banner.drawingScale
        transformOrigin: Language.rtl ? Item.Left : Item.Right
        LayoutMirroring.enabled: false   // an infobar reads left to right like the real one
        LayoutMirroring.childrenInherit: true

        // Only the layout shown is built, and each card builds only its own parts (opening Apps built every
        // part of both layouts for each banner: half of its time on the Trio, 12 Dec). Same drawing.
        // ---- "cards" ----
        Loader {
            anchors.fill: parent
            active: banner.layout === "cards"
            sourceComponent: Rectangle {
            radius: 12
            color: banner.frame
            border.width: 1
            border.color: Tokens.withAlpha(Tokens.sheen, 0.10)
            Row {
                id: cards
                anchors.fill: parent
                anchors.margins: 7
                spacing: 6
                readonly property var parts: [0.17, 0.43, 0.24, 0.16]   // channel, now, next, clock
                Repeater {
                    model: 4
                    Rectangle {
                        id: card
                        required property int index
                        readonly property bool hot: index < 2
                        width: (cards.width - 3 * cards.spacing) * cards.parts[index]
                        height: cards.height
                        radius: 6
                        border.width: 1
                        border.color: Tokens.withAlpha(Tokens.sheen, 0.10)
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: card.hot ? banner.hotFrom : banner.cold }
                            GradientStop { position: 1; color: card.hot ? banner.hotTo : Qt.darker(banner.cold, 1.1) }
                        }
                        // channel: number box, the picon's place, the name
                        Component {
                            id: part0
                            Item {
                            Rectangle { x: 7; y: 7; width: 16; height: 10; radius: 2; color: Qt.darker(banner.hotFrom, 1.6) }
                            Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 23; width: parent.width - 18; height: 16; radius: 8; color: banner.mark
                                Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: Tokens.textPrimary } }
                            Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: parent.height - 15; width: parent.width * 0.6; height: 6; radius: 3; color: Tokens.withAlpha(Tokens.textPrimary, 0.85) }
                            }
                        }
                        // now: the chip, the title, the progress
                        Component {
                            id: part1
                            Item {
                            Rectangle { x: 10; y: 9; width: 22; height: 11; radius: 2; color: banner.accent }
                            Rectangle { x: 38; y: 12; width: parent.width * 0.25; height: 5; radius: 2; color: Tokens.withAlpha(Tokens.textPrimary, 0.6) }
                            Rectangle { x: parent.width - 40; y: 12; width: 30; height: 5; radius: 2; color: banner.soft }
                            Rectangle { x: 10; y: 27; width: parent.width * 0.5; height: 10; radius: 3; color: Tokens.textPrimary }
                            Rectangle { x: 10; y: 43; width: parent.width * 0.32; height: 5; radius: 2; color: Tokens.withAlpha(Tokens.textPrimary, 0.55) }
                            Rectangle { x: 10; y: parent.height - 16; width: parent.width - 20; height: 4; radius: 2; color: Tokens.withAlpha(Tokens.videoScrim, 0.45)
                                Rectangle { width: parent.width * 0.33; height: parent.height; radius: 2
                                    gradient: Gradient { orientation: Gradient.Horizontal
                                        GradientStop { position: 0; color: banner.accent } GradientStop { position: 1; color: banner.soft } } } }
                            }
                        }
                        // next: the label, the title, a line below
                        Component {
                            id: part2
                            Item {
                            Rectangle { x: 10; y: 12; width: parent.width * 0.55; height: 5; radius: 2; color: Tokens.withAlpha(Tokens.textPrimary, 0.75) }
                            Rectangle { x: 10; y: 26; width: parent.width * 0.62; height: 8; radius: 3; color: Tokens.textPrimary }
                            Rectangle { x: 10; y: parent.height - 24; width: parent.width - 20; height: 1; color: Tokens.withAlpha(Tokens.sheen, 0.15) }
                            Rectangle { x: 10; y: parent.height - 15; width: parent.width * 0.5; height: 5; radius: 2; color: Tokens.withAlpha(Tokens.textPrimary, 0.4) }
                            }
                        }
                        // clock: the time, the badges
                        Component {
                            id: part3
                            Item {
                            Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 10; width: parent.width * 0.62; height: 13; radius: 3; color: Tokens.textPrimary }
                            Grid {
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: parent.height - 34
                                columns: 3; spacing: 3
                                Repeater { model: 6
                                    Rectangle { required property int index; width: (card.width - 22) / 3; height: 11; radius: 2
                                        color: index === 5 ? "transparent" : Tokens.withAlpha(Tokens.sheen, 0.16)
                                        border.width: index === 5 ? 1 : 0; border.color: Tokens.withAlpha(Tokens.sheen, 0.12) } }
                            }
                            }
                        }
                        Loader {
                            anchors.fill: parent
                            sourceComponent: [part0, part1, part2, part3][card.index]
                        }
                    }
                }
            }
        }
        }

        // ---- "fade" ----
        Loader {
            anchors.fill: parent
            active: banner.layout === "fade"
            sourceComponent: Item {
            Rectangle {
                anchors.fill: parent
                radius: 12
                gradient: Gradient {
                    GradientStop { position: 0; color: Tokens.withAlpha(banner.frame, 0.55) }
                    GradientStop { position: 1; color: Tokens.withAlpha(banner.frame, 0.92) }
                }
            }
            // the picon's place
            Rectangle { x: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width * 0.11; height: 15; radius: 7.5; color: banner.mark
                Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: Tokens.textPrimary } }
            Rectangle { x: parent.width * 0.16; y: 12; width: 1; height: parent.height - 24; color: Tokens.withAlpha(Tokens.sheen, 0.18) }
            // channel and programme
            Item {
                x: parent.width * 0.16 + 12
                width: parent.width * 0.47
                height: parent.height
                Rectangle { y: 16; width: 8; height: 9; radius: 2; color: banner.accent }
                Rectangle { x: 13; y: 16; width: parent.width * 0.38; height: 9; radius: 3; color: Tokens.textPrimary }
                Rectangle { x: parent.width - 34; y: 18; width: 34; height: 5; radius: 2; color: banner.soft }
                Rectangle { y: 36; width: 20; height: 5; radius: 2; color: banner.accent }
                Rectangle { x: 26; y: 36; width: parent.width * 0.16; height: 5; radius: 2; color: Tokens.withAlpha(Tokens.textPrimary, 0.5) }
                Rectangle { x: 26 + parent.width * 0.16 + 8; y: 33; width: parent.width * 0.32; height: 10; radius: 3; color: Tokens.textPrimary }
                Rectangle { y: 54; width: parent.width; height: 3; radius: 1.5; color: Tokens.withAlpha(Tokens.sheen, 0.2)
                    Rectangle { width: parent.width * 0.33; height: parent.height; radius: 1.5; color: banner.accent }
                    Rectangle { x: parent.width * 0.33 - 4; anchors.verticalCenter: parent.verticalCenter; width: 8; height: 8; radius: 4; color: Tokens.textPrimary; border.width: 2; border.color: banner.accent } }
                Rectangle { y: 68; width: 20; height: 5; radius: 2; color: Tokens.withAlpha(banner.accent, 0.8) }
                Rectangle { x: 26; y: 68; width: parent.width * 0.4; height: 5; radius: 2; color: Tokens.withAlpha(Tokens.textPrimary, 0.55) }
            }
            Rectangle { x: parent.width * 0.66; y: 12; width: 1; height: parent.height - 24; color: Tokens.withAlpha(Tokens.sheen, 0.18) }
            // details: badges, tuner, more badges, the two signal meters
            Item {
                x: parent.width * 0.66 + 12
                width: parent.width * 0.34 - 24
                height: parent.height
                Row { y: 13; spacing: 4
                    Repeater { model: 2; Rectangle { width: 22; height: 12; radius: 3; color: Tokens.withAlpha(banner.accent, 0.3) } } }
                Rectangle { x: parent.width - 30; y: 15; width: 30; height: 8; radius: 2; color: Tokens.textPrimary }
                Rectangle { y: 33; width: parent.width * 0.55; height: 5; radius: 2; color: Tokens.withAlpha(Tokens.textPrimary, 0.6) }
                Row { y: 47; spacing: 4
                    Repeater { model: 5; Rectangle { required property int index; width: (parent.parent.width - 16) / 5; height: 11; radius: 3
                        color: index === 0 || index === 4 ? Tokens.withAlpha(Tokens.sheen, 0.07) : Tokens.withAlpha(Tokens.sheen, 0.2) } } }
                Row { y: 70; spacing: 10
                    Repeater { model: 2; Rectangle { width: (parent.parent.width - 10) / 2; height: 4; radius: 2; color: Tokens.withAlpha(Tokens.sheen, 0.2)
                        Rectangle { width: parent.width * 0.7; height: parent.height; radius: 2; color: banner.accent } } } }
            }
        }
        }
    }

    // "In use": a ribbon across the top corner (the drawing's side; the other corner in Arabic)
    Item {
        visible: banner.inUse
        width: 104
        height: 104
        anchors.top: parent.top
        anchors.right: parent.right   // mirrored: the left corner in Arabic, where the drawing is
        clip: true
        z: 2
        Rectangle {
            readonly property real a: 66   // where the ribbon's middle line meets the two edges
            width: 150
            height: 26
            x: (Language.rtl ? a / 2 : parent.width - a / 2) - width / 2
            y: a / 2 - height / 2
            rotation: Language.rtl ? -45 : 45
            antialiasing: true
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.lighter(Tokens.accent, 1.2) }
                GradientStop { position: 1; color: Qt.darker(Tokens.accent, 1.15) }
            }
            border.width: 1
            border.color: Tokens.withAlpha(Tokens.sheen, 0.25)
            Row {
                anchors.centerIn: parent
                spacing: 4
                TickMark {
                    anchors.verticalCenter: parent.verticalCenter
                    color: Tokens.textPrimary
                    size: 12
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    // the corner shows about 90 px of the ribbon: a longer word (Arabic) gets smaller
                    width: Math.min(implicitWidth, 76)
                    height: 24
                    verticalAlignment: Text.AlignVCenter
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: 11
                    text: qsTranslate("Apps", "In use")
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: 17
                    font.weight: Tokens.weightSemibold
                }
            }
        }
    }
}
