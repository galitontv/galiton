import QtQuick
import QtQuick.Effects
import NoNameOS

// A store item's details page over Apps (DECISIONS "Store catalog for infobar styles, Part 2"; mockup B):
// the big preview (downloaded when the page opens), the name, "by author · version", the description, size,
// languages and licence, then the buttons. Only draws: Apps passes the keys (handle) and does what a
// button means (pressed).
// The preview is a drawn TV (DECISIONS "Store infobar banners and details page"): bezel, sheen, stand, a drawn
// daytime lake picture (Tokens.tvScene) with the style's real bar from the store preview, flat, and the style's colour
// glowing behind it; "What it shows" chips below, in the style's own languages (its banner, ui/styles/README.md).
// row: the Apps row ({ key, title, available, catalog, image, detail, banner }); buttons: [{ key, label }]
Rectangle {
    id: page
    property var row: ({})
    property var buttons: []
    property string note: ""   // a line under the buttons (offline, downloading...)
    readonly property var cat: row.catalog || ({})
    // The style's banner (installed manifest or store catalog); none: the theme's colours, no chips
    readonly property var look: row.banner && row.banner.colours ? row.banner : ({})
    readonly property color accent: look.colours ? look.colours.accent : (row.tile && row.tile.accent) || Tokens.accentHi
    readonly property var shows: Session.styleText(look.shows) || []
    signal pressed(string key)

    color: Tokens.background

    function handle(action) { return actions.handle(action) }
    function reset() { actions.current = buttons.length > 0 ? buttons[0].key : "" }
    onButtonsChanged: if (!buttons.some(b => b.key === actions.current)) reset()
    function sizeText(bytes) {
        return bytes >= 1024 * 1024 ? qsTr("%1 MB").arg((bytes / (1024 * 1024)).toLocaleString(Qt.locale(Language.code), "f", 1))
             : bytes > 0 ? qsTr("%1 KB").arg(Math.max(1, Math.round(bytes / 1024))) : ""
    }
    function languageName(code) {
        return code === "en" ? qsTr("English") : code === "fr" ? qsTr("French") : code === "ar" ? qsTr("Arabic") : code
    }

    // Where we are, and the clock
    Text {
        id: crumb
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: parent.top
        anchors.topMargin: Tokens.safeY
        text: qsTr("Apps › Infobars")
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLabel
    }
    Clock {
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.verticalCenter: crumb.verticalCenter
    }

    // The style's colour, glowing softly behind the preview (idea 2)
    RectangularShadow {
        anchors.fill: bezel
        radius: bezel.radius
        blur: 120
        spread: 6
        color: Tokens.withAlpha(page.accent, 0.32)
    }
    // the TV's own shadow on the "wall" below it
    RectangularShadow {
        anchors.fill: bezel
        anchors.topMargin: 30
        radius: bezel.radius
        offset.y: 16
        blur: 40
        color: Tokens.withAlpha(Tokens.videoScrim, 0.6)
    }
    // The TV: a thin dark bezel with a lighter top edge, and a small stand
    Rectangle {
        id: bezel
        x: stage.x + tv.x - 12
        y: stage.y + tv.y - 12
        width: tv.width + 24
        height: tv.height + 24
        radius: 18
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.lighter(Tokens.surfaceSolid, 1.6) }
            GradientStop { position: 0.08; color: Qt.darker(Tokens.surfaceSolid, 1.6) }
            GradientStop { position: 1; color: Qt.darker(Tokens.surfaceSolid, 2.2) }
        }
        border.width: 1
        border.color: Tokens.withAlpha(Tokens.sheen, 0.14)
    }
    Rectangle {   // stand: the neck
        anchors.horizontalCenter: bezel.horizontalCenter
        anchors.top: bezel.bottom
        width: 90
        height: 12
        color: Qt.darker(Tokens.surfaceSolid, 1.8)
    }
    Rectangle {   // stand: the foot
        anchors.horizontalCenter: bezel.horizontalCenter
        anchors.top: bezel.bottom
        anchors.topMargin: 12
        width: 300
        height: 7
        radius: 3.5
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Qt.darker(Tokens.surfaceSolid, 1.5) }
            GradientStop { position: 0.5; color: Qt.lighter(Tokens.surfaceSolid, 1.4) }
            GradientStop { position: 1; color: Qt.darker(Tokens.surfaceSolid, 1.5) }
        }
    }

    // The big preview (idea 1): a TV picture (drawn here: our own artwork, not a programme) with the bar at the
    // size it has on a TV. Flat: turned in 3D, the bar's text came out jagged on the box (owner, 4 Dec)
    Rectangle {
        id: stage
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: crumb.bottom
        anchors.topMargin: Tokens.spaceL
        width: 1040
        height: 585
        color: "transparent"   // no box around the TV: the TV is the frame

        Item {
            id: tv
            anchors.horizontalCenter: parent.horizontalCenter
            y: 12
            width: 960
            height: 540
            // the picture: a bright day over a lake
            Rectangle {
                anchors.fill: parent
                radius: 8
                gradient: Gradient {
                    GradientStop { position: 0; color: Tokens.tvScene.skyTop }
                    GradientStop { position: 0.45; color: Tokens.tvScene.skyMiddle }
                    GradientStop { position: 0.7; color: Tokens.tvScene.skyGlow }
                    GradientStop { position: 1; color: Tokens.tvScene.ground }
                }
            }
            Canvas {
                id: hills
                anchors.fill: parent
                onAvailableChanged: requestPaint()
                onWidthChanged: requestPaint()
                // a design colour as the canvas wants it
                function css(name, alpha) {
                    const c = Qt.color(Tokens.tvScene[name])
                    return "rgba(" + Math.round(c.r * 255) + "," + Math.round(c.g * 255) + "," + Math.round(c.b * 255) + "," + alpha + ")"
                }
                onPaint: {
                    const c = getContext("2d"), w = width, h = height
                    c.reset()
                    // a bright day over a lake: the bottom (where the bar sits) stays light, so a dark bar stands out
                    const horizon = h * 0.5
                    const sun = c.createRadialGradient(w * 0.62, horizon - h * 0.06, 0, w * 0.62, horizon - h * 0.06, h * 0.3)
                    sun.addColorStop(0, css("sunCore", 1)); sun.addColorStop(0.2, css("sunHalo", 0.6)); sun.addColorStop(1, css("sunEdge", 0))
                    c.fillStyle = sun; c.fillRect(0, 0, w, horizon)
                    const layer = (y0, amp, col, phase) => {
                        c.beginPath(); c.moveTo(0, horizon)
                        for (let x = 0; x <= w; x += 8)
                            c.lineTo(x, y0 + Math.sin(x / w * 6.3 + phase) * amp + Math.sin(x / w * 17 + phase * 2) * amp * 0.3)
                        c.lineTo(w, horizon); c.closePath(); c.fillStyle = col; c.fill()
                    }
                    layer(horizon - h * 0.07, h * 0.03, css("hillFar", 1), 0.4)
                    layer(horizon - h * 0.035, h * 0.025, css("hillMiddle", 1), 2.1)
                    // the lake, lighter toward the viewer, with the sun's glitter on it
                    const water = c.createLinearGradient(0, horizon, 0, h)
                    water.addColorStop(0, css("waterTop", 1)); water.addColorStop(1, css("waterBottom", 1))
                    c.fillStyle = water; c.fillRect(0, horizon, w, h - horizon)
                    for (let i = 0; i < 26; i++) {
                        const t = i / 25, y = horizon + 4 + t * (h - horizon - 8)
                        const half = w * (0.02 + t * 0.07) * (0.6 + 0.4 * Math.sin(i * 2.3))
                        c.fillStyle = css("glint", 0.55 - t * 0.3)
                        c.fillRect(w * 0.62 - half + Math.sin(i * 1.7) * w * 0.01, y, half * 2, 2 + t * 3)
                    }
                }
            }
            // the screens' shade at the bottom, as under the real infobar
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: parent.height * 0.45
                radius: 8
                gradient: Gradient {
                    GradientStop { position: 0; color: "transparent" }
                    GradientStop { position: 1; color: Tokens.withAlpha(Tokens.videoScrim, 0.25) }
                }
            }
            // A "fade" style (Cinematic) draws its black fade from well above its bar: the same soft fade
            // here, so the cropped preview does not start with a hard edge
            Rectangle {
                visible: page.look.layout === "fade" && barBox.visible
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: barBox.top
                height: barBox.height
                gradient: Gradient {
                    GradientStop { position: 0; color: Tokens.withAlpha(Tokens.videoScrim, 0) }
                    GradientStop { position: 1; color: Tokens.withAlpha(Tokens.videoScrim, 0.97) }
                }
            }
            Rectangle {   // and the fade's sides and bottom around the bar, as on a TV
                visible: page.look.layout === "fade" && barBox.visible
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: barBox.top
                anchors.topMargin: -radius   // its round top corners hide under the fade above
                anchors.bottom: parent.bottom
                radius: 8
                color: Tokens.withAlpha(Tokens.videoScrim, 0.97)
            }
            // the bar, from the store's preview picture (store_art.py crops it to the bar)
            Item {
                id: barBox
                readonly property real k: width / Math.max(1, preview.sourceSize.width)   // picture pixels -> here
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: parent.height * 0.04
                width: parent.width * 0.94   // as wide as on a TV (1800 of 1920)
                height: preview.sourceSize.height * k
                clip: true
                visible: preview.status === Image.Ready
                Image {
                    id: preview
                    width: sourceSize.width * barBox.k
                    height: sourceSize.height * barBox.k
                    source: page.cat.previewUrl || ""
                    fillMode: Image.Stretch
                    smooth: true   // no mipmap: colour blocks on the Zero 4K's chip (Logo.qml, 14 Dec)
                    asynchronous: true
                }
            }
            Rectangle {   // the glass: a faint diagonal sheen
                anchors.fill: parent
                radius: 8
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Tokens.withAlpha(Tokens.sheen, 0.06) }
                    GradientStop { position: 0.45; color: Tokens.withAlpha(Tokens.sheen, 0) }
                    GradientStop { position: 1; color: Tokens.withAlpha(Tokens.sheen, 0) }
                }
            }
            Rectangle {   // the TV's edge
                anchors.fill: parent
                radius: 8
                color: "transparent"
                border.width: 1
                border.color: Tokens.withAlpha(Tokens.videoScrim, 0.8)
            }
        }
        // No preview yet: the lake picture, with a line saying why on a dark plate (the lake is too bright for text)
        Rectangle {
            anchors.fill: why
            anchors.margins: -Tokens.spaceM
            radius: Tokens.spaceM
            visible: why.visible
            color: Tokens.withAlpha(Tokens.videoScrim, 0.7)
        }
        Text {
            id: why
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 3 * Tokens.spaceL
            width: Math.min(implicitWidth, parent.width - 4 * Tokens.spaceL)
            horizontalAlignment: Text.AlignHCenter
            visible: preview.status !== Image.Ready
            text: Session.storeJob(page.row.key || "") === "preview" || (Session.storeJobKind === "preview")
                  ? qsTr("Loading the preview…")
                  : Session.storeOffline ? qsTr("The preview needs the internet.") : qsTr("No preview for this style.")
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
        }
    }

    // What it shows (idea 5): below the preview
    Column {
        id: shows
        anchors.left: stage.left
        anchors.top: stage.bottom
        anchors.topMargin: 44
        width: stage.width
        spacing: Tokens.spaceS
        visible: page.shows.length > 0
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            text: qsTr("What it shows")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
        }
        Flow {
            width: parent.width
            spacing: Tokens.spaceS
            Repeater {
                model: page.shows
                Rectangle {
                    required property string modelData
                    width: chip.implicitWidth + 2 * Tokens.spaceM
                    height: chip.implicitHeight + 12
                    radius: height / 2
                    color: Tokens.withAlpha(page.accent, 0.16)
                    border.width: 1
                    border.color: Tokens.withAlpha(page.accent, 0.5)
                    Text {
                        id: chip
                        anchors.centerIn: parent
                        text: modelData
                        textFormat: Text.PlainText   // the style's words, never markup
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                    }
                }
            }
        }
    }

    // Name, author, description, facts, buttons
    Column {
        anchors.left: stage.right
        anchors.leftMargin: Tokens.spaceXL
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: stage.top
        spacing: Tokens.spaceM

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            text: page.row.title || ""
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textTitle
            font.weight: Tokens.weightSemibold
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            elide: Text.ElideRight
            text: [page.cat.author ? qsTr("by %1").arg(page.cat.author) : "",
                   page.cat.version ? qsTr("version %1").arg(page.cat.version) : ""].filter(t => t !== "").join(" · ")
            visible: text !== ""
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            text: page.row.detail || ""
            visible: text !== ""
            wrapMode: Text.Wrap
            maximumLineCount: 5
            elide: Text.ElideRight
            lineHeight: 1.2
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
        }
        Rectangle { width: parent.width; height: 1; color: Tokens.line }
        Grid {
            width: parent.width
            columns: 2
            columnSpacing: Tokens.spaceL
            rowSpacing: Tokens.spaceS
            Repeater {
                model: [[qsTr("Size"), page.sizeText(page.cat.size || 0)],
                        [qsTr("Languages"), (page.cat.languages || []).map(c => page.languageName(c)).join(", ")],
                        [qsTr("Licence"), page.cat.licence || ""]].filter(f => f[1] !== "")
                delegate: Column {
                    required property var modelData
                    width: (parent.width - Tokens.spaceL) / 2
                    spacing: 2
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        text: modelData[0]
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                        text: modelData[1]
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                }
            }
        }
        Rectangle { width: parent.width; height: 1; color: Tokens.line }
        Item { width: 1; height: Tokens.spaceS }
        ButtonRow {
            id: actions
            buttons: page.buttons
            active: page.visible
            onPressed: (key) => page.pressed(key)
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            text: page.note
            visible: text !== ""
            wrapMode: Text.Wrap
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
        }
    }

    HintBar {
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY
        hints: [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Close")]]
    }
}
