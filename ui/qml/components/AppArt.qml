import QtQuick
import NoNameOS

// The artwork of our own apps' tiles (owner, 22 Dec): a shaded symbol and, beside it, the app's name in two weights,
// like the Audio Sync tile. IPTV = a TV with a play sign, Box health = a processor chip with a green pulse. Our own
// drawings (assets/apps, SVG sources in src/). Still pictures, so moving the focus costs nothing. Everything scales
// with the tile; a small face (Options sidebar) shows the symbol alone. Mirrored in Arabic: the symbol on the right.
// kind: "iptv" | "health". title: the app's name, translated. radius: the tile's corners.
Item {
    id: art
    property string kind: "iptv"
    property string title: ""
    property real radius: Tokens.radiusL
    // bare: no background of its own (Home draws the tile's plate under it)
    property bool bare: false
    property int symbolSize: 66   // on Home's small tile
    readonly property color accent: Tokens.accent
    readonly property color accentHi: Tokens.accentHi
    readonly property color pulse: Tokens.ok
    readonly property color sign: kind === "health" ? pulse : accentHi   // tints the second part of the name
    readonly property bool lettered: title !== "" && width >= 160
    // The unit: Home's small tile is 240 wide; a flat tile is held back by its height
    readonly property real unit: Math.min(width / 240, height / 108)
    // The name in two parts: its first word and the rest, "IPTV" as IP + TV
    readonly property bool oneLine: title === "IPTV"
    readonly property int cut: oneLine ? 2 : title.indexOf(" ")
    readonly property string first: cut > 0 ? title.slice(0, cut) : title
    readonly property string rest: cut > 0 ? title.slice(cut).trim() : ""
    // A long name (French) is written smaller, both lines alike, so it is never cut
    readonly property real letterSize: (oneLine ? 31 : 23) * unit
    readonly property real room: width * 0.52
    readonly property int fittedSize: Math.floor(letterSize * Math.min(1, room / Math.max(1, firstSize.advanceWidth, restSize.advanceWidth)))
    TextMetrics {
        id: firstSize
        font.family: Tokens.fontFamily
        font.pixelSize: Math.max(1, Math.round(art.letterSize))
        font.weight: Tokens.weightBold
        text: art.first
    }
    TextMetrics {
        id: restSize
        font.family: Tokens.fontFamily
        font.pixelSize: Math.max(1, Math.round(art.letterSize))
        font.weight: Tokens.weightLight
        text: art.rest
    }

    function roundRect(ctx, x, y, w, h, r) {
        ctx.beginPath()
        ctx.moveTo(x + r, y)
        ctx.lineTo(x + w - r, y)
        ctx.arcTo(x + w, y, x + w, y + r, r)
        ctx.lineTo(x + w, y + h - r)
        ctx.arcTo(x + w, y + h, x + w - r, y + h, r)
        ctx.lineTo(x + r, y + h)
        ctx.arcTo(x, y + h, x, y + h - r, r)
        ctx.lineTo(x, y + r)
        ctx.arcTo(x, y, x + r, y, r)
        ctx.closePath()
    }
    function rgba(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a)
    }

    Loader {
        anchors.fill: parent
        active: !art.bare
        sourceComponent: Canvas {
            readonly property string kind: art.kind
            readonly property color accent: art.accent
            readonly property color accentHi: art.accentHi
            readonly property color pulse: art.pulse
            renderStrategy: Canvas.Immediate
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onKindChanged: requestPaint()
            onAccentChanged: requestPaint()
            onPulseChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d")
                const w = width, h = height
                ctx.reset()
                if (w <= 0 || h <= 0)
                    return
                const r = Math.min(art.radius, h / 2)
                // Background, clipped to the tile's rounded shape
                ctx.save()
                art.roundRect(ctx, 0, 0, w, h, r)
                ctx.clip()
                const bg = ctx.createLinearGradient(w * 0.35, 0, w * 0.65, h)
                if (kind === "health") {
                    bg.addColorStop(0, "#22313b")
                    bg.addColorStop(1, "#121c23")
                } else {
                    bg.addColorStop(0, "#0d2c50")
                    bg.addColorStop(0.7, "#1a5fb4")
                    bg.addColorStop(1, accent)
                }
                ctx.fillStyle = bg
                ctx.fillRect(0, 0, w, h)
                // A soft light: from the top corner (IPTV), a green glow behind the chip (Box health)
                const glow = kind === "health"
                    ? ctx.createRadialGradient(w * 0.5, h * 0.55, 0, w * 0.5, h * 0.55, Math.max(w, h) * 0.45)
                    : ctx.createRadialGradient(w * 0.8, 0, 0, w * 0.8, 0, Math.max(w, h) * 0.7)
                glow.addColorStop(0, kind === "health" ? art.rgba(pulse, 0.35) : art.rgba(accentHi, 0.45))
                glow.addColorStop(1, kind === "health" ? art.rgba(pulse, 0) : art.rgba(accentHi, 0))
                ctx.fillStyle = glow
                ctx.fillRect(0, 0, w, h)
                ctx.restore()

                // A thin light edge all round
                art.roundRect(ctx, 0.5, 0.5, w - 1, h - 1, r)
                ctx.lineWidth = 1
                ctx.strokeStyle = Tokens.withAlpha(Tokens.sheen, kind === "health" ? 0.12 : 0.16)
                ctx.stroke()
            }
        }
    }

    Row {
        anchors.centerIn: parent
        spacing: 8 * art.unit   // the picture has a little air of its own for its shadow
        LayoutMirroring.enabled: Language.rtl
        // A picture (soft shading and shadow), decoded once at the size it is shown
        Image {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(art.symbolSize * art.unit)
            height: width
            sourceSize: Qt.size(width, height)
            source: "qrc:/assets/apps/" + (art.kind === "health" ? "health" : "iptv") + ".png"
            asynchronous: false
        }
        Grid {
            anchors.verticalCenter: parent.verticalCenter
            visible: art.lettered
            columns: art.oneLine ? 2 : 1
            // "IPTV" reads left to right in Arabic too
            LayoutMirroring.enabled: Language.rtl && !art.oneLine
            Text {
                text: art.first
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Math.max(1, art.fittedSize)
                font.weight: Tokens.weightBold
                lineHeight: art.oneLine ? 1 : 0.95
            }
            Text {
                visible: text !== ""
                text: art.rest
                color: Qt.tint(Tokens.sheen, Tokens.withAlpha(art.sign, 0.4))
                font.family: Tokens.fontFamily
                font.pixelSize: Math.max(1, art.fittedSize)
                font.weight: Tokens.weightLight
                lineHeight: art.oneLine ? 1 : 0.95
            }
        }
    }
}
