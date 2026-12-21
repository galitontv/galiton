import QtQuick
import NoNameOS

// Zellige background from Design v2, only for the setup wizard and profile screens:
// a quiet tile of two crossed squares and a ring, faded out towards the middle so
// text stays easy to read. Painted once; it is the same in Arabic (symmetric).
Canvas {
    id: zellige

    readonly property int tile: 140
    readonly property real lineAlpha: 0.10

    function fade(color, alpha) {
        return Qt.rgba(color.r, color.g, color.b, alpha)
    }

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        ctx.fillStyle = Tokens.background
        ctx.fillRect(0, 0, width, height)

        ctx.strokeStyle = fade(Tokens.accentHi, lineAlpha)
        ctx.lineWidth = 2
        const half = tile / 2
        for (let y = 0; y < height; y += tile) {
            for (let x = 0; x < width; x += tile) {
                const cx = x + half
                const cy = y + half
                ctx.strokeRect(x + tile / 4, y + tile / 4, half, half)
                ctx.save()
                ctx.translate(cx, cy)
                ctx.rotate(Math.PI / 4)
                ctx.strokeRect(-tile / 4, -tile / 4, half, half)
                ctx.restore()
                ctx.beginPath()
                ctx.arc(cx, cy, tile / 10, 0, 2 * Math.PI)
                ctx.stroke()
            }
        }

        // Fade: solid in the middle, the pattern shows more towards the edges (an oval, like the design)
        ctx.save()
        ctx.translate(width / 2, height / 2)
        ctx.scale(0.65 * width, 0.70 * height)
        const shade = ctx.createRadialGradient(0, 0, 0, 0, 0, 1)
        shade.addColorStop(0.35, Tokens.background)
        shade.addColorStop(0.75, fade(Tokens.background, 0.55))
        shade.addColorStop(1, fade(Tokens.background, 0.2))
        ctx.fillStyle = shade
        ctx.fillRect(-2, -2, 4, 4)
        ctx.restore()
    }
}
