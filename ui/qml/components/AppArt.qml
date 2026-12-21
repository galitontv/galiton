import QtQuick
import NoNameOS

// The artwork of our own apps' tiles (DECISIONS "Apps screens redesign", owner's pick 29 Nov: style C for
// both, mockup board F): IPTV = a glossy TV on our blue, Box health = a processor chip with a green pulse on
// graphite. Our own drawing (nothing bundled). Painted once at the tile's size (a still picture after that,
// repainted only if the size changes), so moving the focus costs nothing. Drawn in a 300 x 180 design box,
// scaled to the tile and centred; the rounded background fills the whole tile.
// The colours are app artwork, like a logo: built on the skin's accent and ok colours where they fit, the
// dark and light shades fixed. kind: "iptv" | "health". radius: the tile's corners.
Canvas {
    id: art
    property string kind: "iptv"
    property real radius: Tokens.radiusL
    // bare: only the symbol (Home draws a backlit plate under it)
    property bool bare: false
    readonly property color accent: Tokens.accent
    readonly property color accentHi: Tokens.accentHi
    readonly property color pulse: Tokens.ok

    renderStrategy: Canvas.Immediate
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onKindChanged: requestPaint()
    onAccentChanged: requestPaint()
    onPulseChanged: requestPaint()
    onBareChanged: requestPaint()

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

    onPaint: {
        const ctx = getContext("2d")
        const w = width, h = height
        ctx.reset()
        if (w <= 0 || h <= 0)
            return
        const r = Math.min(radius, h / 2)

        // Background, clipped to the tile's rounded shape
        if (!bare) {
        ctx.save()
        roundRect(ctx, 0, 0, w, h, r)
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
        glow.addColorStop(0, kind === "health" ? rgba(pulse, 0.35) : rgba(accentHi, 0.45))
        glow.addColorStop(1, kind === "health" ? rgba(pulse, 0) : rgba(accentHi, 0))
        ctx.fillStyle = glow
        ctx.fillRect(0, 0, w, h)
        ctx.restore()

        // A thin light edge all round
        roundRect(ctx, 0.5, 0.5, w - 1, h - 1, r)
        ctx.lineWidth = 1
        ctx.strokeStyle = Tokens.withAlpha(Tokens.sheen, kind === "health" ? 0.12 : 0.16)
        ctx.stroke()
        }

        // The symbol, in design units (300 x 180 box), centred
        const s = Math.min(w / 300, h / 180)
        ctx.save()
        ctx.lineCap = "round"
        ctx.lineJoin = "round"
        if (kind === "health") {
            ctx.translate(w / 2 - 64 * s, h / 2 - 64 * s)
            ctx.scale(s, s)
            // pins on all four sides
            ctx.strokeStyle = "#7f909c"
            ctx.lineWidth = 5
            ctx.beginPath()
            for (const p of [44, 64, 84]) {
                ctx.moveTo(p, 14); ctx.lineTo(p, 26)
                ctx.moveTo(p, 102); ctx.lineTo(p, 114)
                ctx.moveTo(14, p); ctx.lineTo(26, p)
                ctx.moveTo(102, p); ctx.lineTo(114, p)
            }
            ctx.stroke()
            // the chip
            roundRect(ctx, 26, 26, 76, 76, 14)
            ctx.fillStyle = "#2b3c47"
            ctx.fill()
            ctx.lineWidth = 3
            ctx.strokeStyle = "#9fb0bc"
            ctx.stroke()
            // the pulse line
            ctx.beginPath()
            ctx.moveTo(34, 66); ctx.lineTo(50, 66); ctx.lineTo(56, 52); ctx.lineTo(66, 80)
            ctx.lineTo(74, 60); ctx.lineTo(80, 66); ctx.lineTo(94, 66)
            ctx.lineWidth = 6
            ctx.strokeStyle = Qt.lighter(pulse, 1.15)
            ctx.stroke()
        } else {
            ctx.translate(w / 2 - 70 * s, h / 2 - 64 * s)
            ctx.scale(s, s)
            // the set
            roundRect(ctx, 8, 10, 124, 82, 14)
            ctx.fillStyle = "#e8f2fb"
            ctx.fill()
            // its screen
            roundRect(ctx, 16, 18, 108, 66, 9)
            const screen = ctx.createLinearGradient(0, 18, 0, 84)
            screen.addColorStop(0, "#9fd0ff")
            screen.addColorStop(1, "#3f86d9")
            ctx.fillStyle = screen
            ctx.fill()
            // the gloss on the screen's top
            ctx.beginPath()
            ctx.moveTo(16, 46)
            ctx.quadraticCurveTo(70, 30, 124, 40)
            ctx.lineTo(124, 27)
            ctx.quadraticCurveTo(124, 18, 115, 18)
            ctx.lineTo(25, 18)
            ctx.quadraticCurveTo(16, 18, 16, 27)
            ctx.closePath()
            ctx.fillStyle = Tokens.withAlpha(Tokens.sheen, 0.28)
            ctx.fill()
            // play
            ctx.beginPath()
            ctx.moveTo(62, 38); ctx.lineTo(84, 51); ctx.lineTo(62, 64)
            ctx.closePath()
            ctx.fillStyle = "#ffffff"
            ctx.fill()
            // the stand
            ctx.strokeStyle = "#e8f2fb"
            ctx.lineWidth = 8
            ctx.beginPath()
            ctx.moveTo(70, 92); ctx.lineTo(70, 106)
            ctx.moveTo(52, 108); ctx.lineTo(88, 108)
            ctx.stroke()
        }
        ctx.restore()
    }
}
