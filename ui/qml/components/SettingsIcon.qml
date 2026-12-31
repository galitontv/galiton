import QtQuick
import NoNameOS

// Line icons for the Settings categories, drawn once per change (no image files, so nothing to
// license). kind: "picture" (TV screen), "dish" (satellite dish), "layout" (window panes), "wifi",
// "record" (dot in a ring), "grid" (four tiles), "gear" (sun-like wheel), "help" (question mark in a
// ring), "external" (box with an arrow out: "opens Enigma2's own screen"). Also used by Home's side
// menu (owner, 12 Dec): "home" (house), "guide" (programme rows), "search" (magnifier), "movies" (film
// frame with a play sign), "cog" (a toothed wheel), "adjust" (three sliders with knobs: Settings in the side menu, owner 12 Dec).
// Box health card titles (owner, 12 Dec): "chip", "thermo", "updown", "memory", "drive", "list". Dish & tuners: "swap"
// (two arrows), "undo" (an arrow turning back). Icons never mirror.
Item {
    id: icon
    property string kind: "picture"
    property color tone: Tokens.accentHi
    property real lineWidth: Math.max(2, width / 14)
    LayoutMirroring.enabled: false
    // Drawn once per kind, colour and size, then shown from memory (IconCache)
    readonly property string cacheKey: width > 0 && height > 0
        ? "s|" + kind + "|" + tone + "|" + Math.round(width) + "x" + Math.round(height) + "|" + lineWidth : ""
    readonly property string cached: IconCache.get(cacheKey)

    Image {
        anchors.fill: parent
        visible: icon.cached !== ""
        source: icon.cached
        asynchronous: false
        smooth: false
    }
    Loader {
        anchors.fill: parent
        active: icon.cached === "" && icon.cacheKey !== ""
        sourceComponent: Canvas {
            readonly property string kind: icon.kind
            readonly property color tone: icon.tone
            readonly property real lineWidth: icon.lineWidth
            onKindChanged: requestPaint()
            onToneChanged: requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            // Saved once per drawing, a moment later (toDataURL itself reports "painted" again)
            property string savedKey: ""
            onPainted: {
                const key = icon.cacheKey
                if (key === "" || key === savedKey)
                    return
                savedKey = key
                Qt.callLater(() => { if (key === icon.cacheKey) IconCache.put(key, toDataURL("image/png")) })
            }

            onPaint: {
                const ctx = getContext("2d")
                const w = width, h = height, s = Math.min(w, h)
                ctx.reset()
                ctx.strokeStyle = tone
                ctx.fillStyle = tone
                ctx.lineWidth = lineWidth
                ctx.lineCap = "round"
                ctx.lineJoin = "round"
                const x0 = (w - s) / 2, y0 = (h - s) / 2
                function p(fx, fy) { return [x0 + fx * s, y0 + fy * s] }
                function line(points) {
                    ctx.moveTo(...p(points[0][0], points[0][1]))
                    for (let i = 1; i < points.length; ++i)
                        ctx.lineTo(...p(points[i][0], points[i][1]))
                }
                function dot(fx, fy, r) {
                    ctx.beginPath()
                    ctx.arc(...p(fx, fy), r * s, 0, Math.PI * 2)
                    ctx.fill()
                }
                ctx.beginPath()
                if (kind === "picture") {
                    const a = p(0.12, 0.2), b = p(0.88, 0.68)
                    ctx.roundedRect(a[0], a[1], b[0] - a[0], b[1] - a[1], s * 0.06, s * 0.06)
                    line([[0.5, 0.68], [0.5, 0.8]])
                    line([[0.32, 0.82], [0.68, 0.82]])
                    ctx.stroke()
                } else if (kind === "dish") {
                    // A dish facing up and right: half a circle on the line from top left to bottom right
                    ctx.arc(...p(0.42, 0.58), 0.31 * s, Math.PI * 0.25, Math.PI * 1.25)
                    ctx.closePath()
                    line([[0.42, 0.58], [0.66, 0.34]])
                    ctx.stroke()
                    dot(0.7, 0.3, 0.06)
                } else if (kind === "layout") {
                    const a = p(0.16, 0.2), b = p(0.84, 0.8)
                    ctx.roundedRect(a[0], a[1], b[0] - a[0], b[1] - a[1], s * 0.06, s * 0.06)
                    line([[0.16, 0.38], [0.84, 0.38]])
                    line([[0.4, 0.38], [0.4, 0.8]])
                    ctx.stroke()
                } else if (kind === "wifi") {
                    for (const r of [0.16, 0.32, 0.48]) {
                        ctx.beginPath()
                        ctx.arc(...p(0.5, 0.8), r * s, Math.PI * 1.25, Math.PI * 1.75)
                        ctx.stroke()
                    }
                    dot(0.5, 0.8, 0.06)
                } else if (kind === "record") {
                    ctx.arc(...p(0.5, 0.5), 0.36 * s, 0, Math.PI * 2)
                    ctx.stroke()
                    dot(0.5, 0.5, 0.14)
                } else if (kind === "grid") {
                    for (const corner of [[0.18, 0.18], [0.56, 0.18], [0.18, 0.56], [0.56, 0.56]]) {
                        const a = p(corner[0], corner[1])
                        ctx.roundedRect(a[0], a[1], 0.26 * s, 0.26 * s, s * 0.05, s * 0.05)
                    }
                    ctx.stroke()
                } else if (kind === "gear") {
                    ctx.arc(...p(0.5, 0.5), 0.14 * s, 0, Math.PI * 2)
                    for (let i = 0; i < 8; ++i) {
                        const angle = i * Math.PI / 4
                        ctx.moveTo(x0 + s * (0.5 + 0.26 * Math.cos(angle)), y0 + s * (0.5 + 0.26 * Math.sin(angle)))
                        ctx.lineTo(x0 + s * (0.5 + 0.38 * Math.cos(angle)), y0 + s * (0.5 + 0.38 * Math.sin(angle)))
                    }
                    ctx.stroke()
                } else if (kind === "help") {
                    ctx.arc(...p(0.5, 0.5), 0.4 * s, 0, Math.PI * 2)
                    ctx.stroke()
                    ctx.beginPath()
                    ctx.arc(...p(0.5, 0.41), 0.12 * s, Math.PI, Math.PI * 2.4)
                    ctx.lineTo(...p(0.5, 0.6))
                    ctx.stroke()
                    dot(0.5, 0.72, 0.045)
                } else if (kind === "home") {
                    line([[0.14, 0.5], [0.5, 0.18], [0.86, 0.5]])
                    line([[0.24, 0.42], [0.24, 0.82], [0.76, 0.82], [0.76, 0.42]])
                    line([[0.42, 0.82], [0.42, 0.6], [0.58, 0.6], [0.58, 0.82]])
                    ctx.stroke()
                } else if (kind === "guide") {
                    // programme rows of different lengths, as in the Guide's grid
                    const a = p(0.14, 0.2), b = p(0.86, 0.8)
                    ctx.roundedRect(a[0], a[1], b[0] - a[0], b[1] - a[1], s * 0.06, s * 0.06)
                    line([[0.14, 0.4], [0.86, 0.4]])
                    line([[0.14, 0.6], [0.86, 0.6]])
                    line([[0.36, 0.2], [0.36, 0.4]])
                    line([[0.6, 0.4], [0.6, 0.6]])
                    line([[0.44, 0.6], [0.44, 0.8]])
                    ctx.stroke()
                } else if (kind === "search") {
                    ctx.arc(...p(0.44, 0.44), 0.26 * s, 0, Math.PI * 2)
                    line([[0.64, 0.64], [0.84, 0.84]])
                    ctx.stroke()
                } else if (kind === "movies") {
                    const a = p(0.14, 0.22), b = p(0.86, 0.78)
                    ctx.roundedRect(a[0], a[1], b[0] - a[0], b[1] - a[1], s * 0.08, s * 0.08)
                    ctx.stroke()
                    ctx.beginPath()
                    line([[0.43, 0.38], [0.62, 0.5], [0.43, 0.62]])
                    ctx.closePath()
                    ctx.fill()
                } else if (kind === "cog") {
                    // 8 square teeth around a ring, and the hole in the middle
                    const cx = x0 + s * 0.5, cy = y0 + s * 0.5, outer = s * 0.41, base = s * 0.31
                    for (let i = 0; i < 8; ++i) {
                        const a = i * Math.PI / 4
                        const pts = [[base, a - 0.3], [outer, a - 0.19], [outer, a + 0.19], [base, a + 0.3]]
                        for (let j = 0; j < pts.length; ++j) {
                            const px = cx + pts[j][0] * Math.cos(pts[j][1]), py = cy + pts[j][0] * Math.sin(pts[j][1])
                            if (i === 0 && j === 0)
                                ctx.moveTo(px, py)
                            else
                                ctx.lineTo(px, py)
                        }
                        const next = (i + 1) * Math.PI / 4 - 0.3
                        ctx.arc(cx, cy, base, a + 0.3, next)
                    }
                    ctx.closePath()
                    ctx.moveTo(cx + s * 0.13, cy)
                    ctx.arc(cx, cy, s * 0.13, 0, Math.PI * 2)
                    ctx.stroke()
                } else if (kind === "adjust") {
                    // three sliders, each line broken by its knob (a ring) at a different place
                    for (const row of [[0.2, 0.64], [0.5, 0.34], [0.8, 0.58]]) {
                        const y = row[0], k = row[1], r = 0.08
                        line([[0.14, y], [k - r, y]])
                        line([[k + r, y], [0.86, y]])
                        ctx.moveTo(...p(k + r, y))
                        ctx.arc(...p(k, y), r * s, 0, Math.PI * 2)
                    }
                    ctx.stroke()
                } else if (kind === "chip") {
                    // Box health cards (owner, 12 Dec): a processor with pins on each side
                    const a = p(0.28, 0.28), b = p(0.72, 0.72)
                    ctx.roundedRect(a[0], a[1], b[0] - a[0], b[1] - a[1], s * 0.07, s * 0.07)
                    for (const f of [0.4, 0.6]) {
                        line([[f, 0.12], [f, 0.28]]); line([[f, 0.72], [f, 0.88]])
                        line([[0.12, f], [0.28, f]]); line([[0.72, f], [0.88, f]])
                    }
                    ctx.stroke()
                    ctx.beginPath()
                    const c = p(0.42, 0.42)
                    ctx.rect(c[0], c[1], s * 0.16, s * 0.16)
                    ctx.fill()
                } else if (kind === "thermo") {
                    const a = p(0.4, 0.12)
                    ctx.roundedRect(a[0], a[1], s * 0.2, s * 0.5, s * 0.1, s * 0.1)
                    ctx.stroke()
                    ctx.beginPath()
                    line([[0.5, 0.34], [0.5, 0.66]])
                    ctx.stroke()
                    dot(0.5, 0.72, 0.15)
                } else if (kind === "updown") {
                    line([[0.34, 0.84], [0.34, 0.16]])
                    line([[0.18, 0.32], [0.34, 0.16], [0.5, 0.32]])
                    line([[0.66, 0.16], [0.66, 0.84]])
                    line([[0.5, 0.68], [0.66, 0.84], [0.82, 0.68]])
                    ctx.stroke()
                } else if (kind === "swap") {
                    line([[0.16, 0.34], [0.84, 0.34]])
                    line([[0.68, 0.18], [0.84, 0.34], [0.68, 0.5]])
                    line([[0.84, 0.66], [0.16, 0.66]])
                    line([[0.32, 0.5], [0.16, 0.66], [0.32, 0.82]])
                    ctx.stroke()
                } else if (kind === "undo") {
                    ctx.arc(...p(0.54, 0.56), 0.28 * s, Math.PI * 1.15, Math.PI * 2.75)
                    line([[0.2, 0.22], [0.27, 0.45], [0.5, 0.38]])
                    ctx.stroke()
                } else if (kind === "memory") {
                    const a = p(0.12, 0.3)
                    ctx.roundedRect(a[0], a[1], s * 0.76, s * 0.34, s * 0.05, s * 0.05)
                    for (const f of [0.26, 0.42, 0.58, 0.74])
                        line([[f, 0.64], [f, 0.8]])
                    ctx.stroke()
                } else if (kind === "drive") {
                    const a = p(0.12, 0.24)
                    ctx.roundedRect(a[0], a[1], s * 0.76, s * 0.52, s * 0.1, s * 0.1)
                    line([[0.12, 0.56], [0.88, 0.56]])
                    ctx.stroke()
                    dot(0.72, 0.66, 0.045)
                } else if (kind === "list") {
                    for (const y of [0.28, 0.5, 0.72])
                        line([[0.4, y], [0.86, y]])
                    ctx.stroke()
                    for (const y of [0.28, 0.5, 0.72])
                        dot(0.2, y, 0.06)
                } else if (kind === "external") {
                    line([[0.48, 0.24], [0.18, 0.24], [0.18, 0.82], [0.76, 0.82], [0.76, 0.52]])
                    line([[0.44, 0.56], [0.84, 0.16]])
                    line([[0.58, 0.16], [0.84, 0.16], [0.84, 0.42]])
                    ctx.stroke()
                }
            }
        }
    }
}
