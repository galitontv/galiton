import QtQuick
import NoNameOS

// A profile's icon: one of our own 8 drawn symbols (Settings.profileIcons) in the background colour
// on a circle of the icon's own colour (skin tokens, "profile" group). Drawn in code like AppIcon,
// so there is no picture file to license. The symbol is never mirrored (it reads the same in Arabic).
// Shapes: docs/DECISIONS.md "Profiles" (mockup boards P1-P4).
Item {
    id: root
    property string icon: "star"
    property real size: 120
    width: size
    height: size
    // No LayoutMirroring switch here: it would also stop the icon's own place from mirroring (it sat
    // outside the safe area in Arabic). The drawing itself is never mirrored by the layout.

    // Strokes on a 24 x 24 grid, the same as the approved mockup
    readonly property var paths: ({
        star: ["M12 3.5l2.6 5.6 6 .6-4.5 4 1.3 6-5.4-3.1-5.4 3.1 1.3-6-4.5-4 6-.6z"],
        moon: ["M19.5 14.5A8 8 0 1 1 9.5 4.5a6.3 6.3 0 0 0 10 10z"],
        sun: ["M16 12A4 4 0 1 1 8 12A4 4 0 1 1 16 12z",
              "M12 2.5v2.5M12 19v2.5M2.5 12H5M19 12h2.5M5.3 5.3l1.8 1.8M16.9 16.9l1.8 1.8M5.3 18.7l1.8-1.8M16.9 7.1l1.8-1.8"],
        leaf: ["M5 19c0-8 5.5-14 15-14 0 9.5-6 15-14 15z", "M5 19l8-8"],
        waves: ["M3 9.5c3-3 6 3 9 0s6 3 9 0", "M3 14.5c3-3 6 3 9 0s6 3 9 0"],
        mountain: ["M2.5 19.5l6.5-11 4.5 7 3-4.5 5 8.5z"],
        music: ["M9 18V6l10-2v12", "M9 18A2.5 2.5 0 1 1 4 18A2.5 2.5 0 1 1 9 18z",
                "M19 16A2.5 2.5 0 1 1 14 16A2.5 2.5 0 1 1 19 16z"],
        heart: ["M12 20s-7.5-4.6-7.5-10.2A4.2 4.2 0 0 1 12 7.3a4.2 4.2 0 0 1 7.5 2.5C19.5 15.4 12 20 12 20z"]
    })

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: Tokens.profileColor(root.icon)
    }
    Canvas {
        id: glyph
        anchors.centerIn: parent
        width: root.size * 0.54
        height: width
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.scale(width / 24, height / 24)
            ctx.strokeStyle = Tokens.background
            ctx.lineWidth = root.size < 80 ? 2.1 : 1.8
            ctx.lineCap = "round"
            ctx.lineJoin = "round"
            for (const d of (root.paths[root.icon] || root.paths.star)) {
                ctx.path = d
                ctx.stroke()
            }
        }
    }
    onIconChanged: glyph.requestPaint()
    onSizeChanged: glyph.requestPaint()
    Connections {
        target: Skin
        function onChanged() { glyph.requestPaint() }
    }
}
