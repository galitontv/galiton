import QtQuick
import NoNameOS

// A small line drawing on a 24 x 24 grid (our own strokes, like ProfileIcon: no picture file to
// license). Used by the notifications bell and panel; `name` picks one of Notifications.glyphs.
// Never mirrored in Arabic.
Canvas {
    id: glyph
    property string name: "bell"
    property color color: Tokens.textPrimary
    property real stroke: 2

    width: 32
    height: 32
    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        ctx.scale(width / 24, height / 24)
        ctx.strokeStyle = glyph.color
        ctx.lineWidth = glyph.stroke
        ctx.lineCap = "round"
        ctx.lineJoin = "round"
        for (const d of (Notifications.glyphs[glyph.name] || Notifications.glyphs.bell)) {
            ctx.path = d
            ctx.stroke()
        }
    }
    onNameChanged: requestPaint()
    onColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    Connections {
        target: Skin
        function onChanged() { glyph.requestPaint() }
    }
}
