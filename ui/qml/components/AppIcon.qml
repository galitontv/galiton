import QtQuick
import NoNameOS

// Line icons for the Apps center tiles and the IPTV app, drawn once per change (no image files, so
// nothing to license). kind: "iptv" (screen with a play sign), "skin" (palette), "add" (plus),
// "account" (list with lines), "star" (filled: a favourite), "health" (screen with a pulse line),
// "retry" (a circular arrow: Try again in the store), "search" (a magnifier), "plugin" (a square with a plus: a plugin from a feed), "store" (a shopping bag: the Store entry, "Get more in the Store"), "grid" (four squares: All), "infobar" (a screen with a bottom bar), "pin" (a drawing pin: an app on Home), "module" (an arrow out of a box), "dish" / "aerial" / "globe" (signal source in the Cinematic infobar: satellite, terrestrial/cable, IPTV). Always drawn left to right (icons do not mirror).
Item {
    id: icon
    property string kind: "iptv"
    property color tone: Tokens.accentHi
    property real lineWidth: Math.max(2, width / 16)
    LayoutMirroring.enabled: false
    // Drawn once per kind, colour and size, then shown from memory (IconCache)
    readonly property string cacheKey: width > 0 && height > 0
        ? "a|" + kind + "|" + tone + "|" + Math.round(width) + "x" + Math.round(height) + "|" + lineWidth : ""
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
                ctx.beginPath()
                if (kind === "iptv") {
                    const a = p(0.12, 0.2), b = p(0.88, 0.72)
                    ctx.roundedRect(a[0], a[1], b[0] - a[0], b[1] - a[1], s * 0.07, s * 0.07)
                    ctx.moveTo(...p(0.34, 0.88)); ctx.lineTo(...p(0.66, 0.88))
                    ctx.stroke()
                    ctx.beginPath()
                    ctx.moveTo(...p(0.43, 0.34)); ctx.lineTo(...p(0.64, 0.46)); ctx.lineTo(...p(0.43, 0.58)); ctx.closePath()
                    ctx.fill()
                } else if (kind === "pin") {
                    // A drawing pin, leaning: head, collar and body filled, the needle a line
                    ctx.translate(w / 2, h / 2)
                    ctx.rotate(Math.PI / 5)
                    ctx.translate(-w / 2, -h / 2)
                    const q = (fx, fy) => ctx.lineTo(...p(fx, fy))
                    ctx.moveTo(...p(0.32, 0.1))
                    q(0.68, 0.1); q(0.62, 0.2); q(0.62, 0.42); q(0.78, 0.6); q(0.22, 0.6); q(0.38, 0.42); q(0.38, 0.2)
                    ctx.closePath()
                    ctx.fill()
                    ctx.moveTo(...p(0.5, 0.6))
                    q(0.5, 0.94)
                    ctx.stroke()
                } else if (kind === "skin") {
                    ctx.arc(x0 + s / 2, y0 + s / 2, s * 0.38, 0, Math.PI * 2)
                    ctx.stroke()
                    for (const dot of [[0.36, 0.4], [0.5, 0.3], [0.64, 0.4], [0.62, 0.6]]) {
                        ctx.beginPath()
                        ctx.arc(...p(dot[0], dot[1]), s * 0.05, 0, Math.PI * 2)
                        ctx.fill()
                    }
                } else if (kind === "add") {
                    ctx.moveTo(...p(0.5, 0.2)); ctx.lineTo(...p(0.5, 0.8))
                    ctx.moveTo(...p(0.2, 0.5)); ctx.lineTo(...p(0.8, 0.5))
                    ctx.stroke()
                } else if (kind === "search") {
                    // a magnifier: the lens, then its handle
                    ctx.arc(x0 + s * 0.44, y0 + s * 0.44, s * 0.28, 0, Math.PI * 2)
                    ctx.moveTo(...p(0.65, 0.65)); ctx.lineTo(...p(0.86, 0.86))
                    ctx.stroke()
                } else if (kind === "plugin") {
                    // a rounded square with a plus: a plugin from a feed
                    const a = p(0.16, 0.16), b = p(0.84, 0.84)
                    ctx.roundedRect(a[0], a[1], b[0] - a[0], b[1] - a[1], s * 0.12, s * 0.12)
                    ctx.moveTo(...p(0.5, 0.36)); ctx.lineTo(...p(0.5, 0.64))
                    ctx.moveTo(...p(0.36, 0.5)); ctx.lineTo(...p(0.64, 0.5))
                    ctx.stroke()
                } else if (kind === "store") {
                    // a shopping bag: its body, then the handle over it
                    ctx.moveTo(...p(0.2, 0.36)); ctx.lineTo(...p(0.8, 0.36)); ctx.lineTo(...p(0.75, 0.86)); ctx.lineTo(...p(0.25, 0.86)); ctx.closePath()
                    ctx.stroke()
                    ctx.beginPath()
                    ctx.arc(x0 + s * 0.5, y0 + s * 0.36, s * 0.15, Math.PI, 0)
                    ctx.stroke()
                } else if (kind === "retry") {
                    // three quarters of a circle, clockwise from the left, with a filled arrow head at its end (top)
                    ctx.arc(x0 + s / 2, y0 + s / 2, s * 0.3, Math.PI, Math.PI * 2.5 - 0.2)
                    ctx.stroke()
                    ctx.beginPath()
                    const tip = p(0.5, 0.2)
                    ctx.moveTo(tip[0] + s * 0.02, tip[1] - s * 0.14); ctx.lineTo(tip[0] + s * 0.2, tip[1]); ctx.lineTo(tip[0] + s * 0.02, tip[1] + s * 0.14)
                    ctx.closePath()
                    ctx.fill()
                } else if (kind === "star") {
                    for (let i = 0; i < 10; ++i) {
                        const r = (i % 2 === 0 ? 0.46 : 0.19) * s
                        const angle = -Math.PI / 2 + i * Math.PI / 5
                        const x = x0 + s / 2 + r * Math.cos(angle), y = y0 + s * 0.53 + r * Math.sin(angle)
                        if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y)
                    }
                    ctx.closePath()
                    ctx.fill()
                } else if (kind === "health") {
                    const a = p(0.12, 0.2), b = p(0.88, 0.8)
                    ctx.roundedRect(a[0], a[1], b[0] - a[0], b[1] - a[1], s * 0.08, s * 0.08)
                    ctx.stroke()
                    ctx.beginPath()
                    const pulse = [[0.2, 0.52], [0.36, 0.52], [0.44, 0.32], [0.55, 0.7], [0.63, 0.44], [0.69, 0.52], [0.8, 0.52]]
                    ctx.moveTo(...p(pulse[0][0], pulse[0][1]))
                    for (let i = 1; i < pulse.length; ++i)
                        ctx.lineTo(...p(pulse[i][0], pulse[i][1]))
                    ctx.stroke()
                } else if (kind === "dish") {
                    // satellite dish: a bowl facing up-right, with its arm and feed
                    ctx.arc(...p(0.4, 0.6), s * 0.36, Math.PI * 0.25, Math.PI * 1.25, false)
                    ctx.closePath()
                    ctx.stroke()
                    ctx.beginPath()
                    ctx.moveTo(...p(0.4, 0.6)); ctx.lineTo(...p(0.74, 0.26))
                    ctx.stroke()
                    ctx.beginPath()
                    ctx.arc(...p(0.78, 0.22), s * 0.08, 0, Math.PI * 2)
                    ctx.fill()
                } else if (kind === "aerial") {
                    // terrestrial aerial: a mast with a dot and two arcs on each side
                    ctx.moveTo(...p(0.5, 0.46)); ctx.lineTo(...p(0.5, 0.9))
                    ctx.moveTo(...p(0.36, 0.9)); ctx.lineTo(...p(0.64, 0.9))
                    ctx.stroke()
                    ctx.beginPath()
                    ctx.arc(...p(0.5, 0.36), s * 0.06, 0, Math.PI * 2)
                    ctx.fill()
                    for (const r of [0.18, 0.34]) {
                        ctx.beginPath()
                        ctx.arc(...p(0.5, 0.36), s * r, Math.PI * 0.75, Math.PI * 1.25, false)
                        ctx.stroke()
                        ctx.beginPath()
                        ctx.arc(...p(0.5, 0.36), s * r, Math.PI * 1.75, Math.PI * 2.25, false)
                        ctx.stroke()
                    }
                } else if (kind === "globe") {
                    ctx.arc(x0 + s / 2, y0 + s / 2, s * 0.38, 0, Math.PI * 2)
                    ctx.moveTo(...p(0.12, 0.5)); ctx.lineTo(...p(0.88, 0.5))
                    ctx.stroke()
                    ctx.beginPath()
                    ctx.ellipse(x0 + s * 0.33, y0 + s * 0.12, s * 0.34, s * 0.76)
                    ctx.stroke()
                } else if (kind === "grid") {
                    // four rounded squares: everything (Apps sidebar "All")
                    for (const c of [[0.16, 0.16], [0.54, 0.16], [0.16, 0.54], [0.54, 0.54]]) {
                        const q = p(c[0], c[1])
                        ctx.roundedRect(q[0], q[1], s * 0.3, s * 0.3, s * 0.06, s * 0.06)
                    }
                    ctx.stroke()
                } else if (kind === "infobar") {
                    // a screen with a bar along its bottom: an infobar style
                    const a = p(0.12, 0.18), b = p(0.88, 0.82)
                    ctx.roundedRect(a[0], a[1], b[0] - a[0], b[1] - a[1], s * 0.08, s * 0.08)
                    ctx.stroke()
                    ctx.beginPath()
                    const c = p(0.22, 0.58), d = p(0.78, 0.72)
                    ctx.roundedRect(c[0], c[1], d[0] - c[0], d[1] - c[1], s * 0.04, s * 0.04)
                    ctx.fill()
                } else if (kind === "module") {
                    // a box with an arrow going out of it: opens one of the box's own screens
                    ctx.moveTo(...p(0.5, 0.2)); ctx.lineTo(...p(0.2, 0.2)); ctx.lineTo(...p(0.2, 0.8))
                    ctx.lineTo(...p(0.8, 0.8)); ctx.lineTo(...p(0.8, 0.5))
                    ctx.moveTo(...p(0.46, 0.54)); ctx.lineTo(...p(0.82, 0.18))
                    ctx.moveTo(...p(0.6, 0.18)); ctx.lineTo(...p(0.82, 0.18)); ctx.lineTo(...p(0.82, 0.4))
                    ctx.stroke()
                } else if (kind === "account") {
                    const a = p(0.16, 0.18), b = p(0.84, 0.82)
                    ctx.roundedRect(a[0], a[1], b[0] - a[0], b[1] - a[1], s * 0.08, s * 0.08)
                    for (const y of [0.38, 0.5, 0.62]) {
                        ctx.moveTo(...p(0.32, y)); ctx.lineTo(...p(0.68, y))
                    }
                    ctx.stroke()
                }
            }
        }
    }
}
