import QtQuick
import QtQuick.Shapes
import NoNameOS

// A small live line chart (Box health app): the newest value on the right, older ones to the left.
// series: [{ values: [numbers], color, fill (true: a shade under the line that fades downward),
// width (optional, the line's thickness) }], up to 4. dotText: a small bubble above the newest value.
// Drawn by the graphics chip (Qt Quick Shapes: a line of points, no painted picture to upload), so a
// new value costs very little; the software renderer draws it too. Never animated. Never mirrored:
// time runs left to right in every language.
// (First version painted on a Canvas: 30 ms of the main thread per update on the Zero 4K.)
// Core lanes (owner's pick B, 11 Dec): the line is drawn as the mean of the last `smoothing` values
// (the numbers shown next to it stay exact), a fading shade and a dot on the newest value.
Item {
    id: chart

    property var series: []
    property real maxValue: 100
    property int points: 60          // how many values fit across
    property int gridLines: 4        // 0: only a base line at the bottom
    property string scaleText: ""    // what the top line stands for ("25 %"), shown on it at the left (the newest values are on the right)
    property int smoothing: 1        // draw each point as the mean of this many values (1: as they are)
    property real lineWidth: 3
    property bool showDot: true      // a dot on the newest value of the first series
    property string dotText: ""      // shown in a bubble above that dot (Network: the speed now)

    LayoutMirroring.enabled: false
    LayoutMirroring.childrenInherit: true

    function line(i) {
        const s = series[i]
        if (!s || !s.values || s.values.length < 2 || width <= 0 || height <= 0)
            return []
        const v = s.values, first = v.length - 1, n = Math.max(1, smoothing)
        const step = width / Math.max(1, points - 1), top = Math.max(maxValue, 0.0001)
        const pad = lineWidth / 2 + 1
        const ys = []
        for (let k = 0; k <= first; ++k) {
            let sum = 0, count = 0
            for (let j = Math.max(0, k - n + 1); j <= k; ++j) {
                sum += v[j] || 0
                ++count
            }
            const value = sum / count
            ys.push(height - pad - Math.max(0, Math.min(1, value / top)) * (height - 2 * pad))
        }
        return curve(ys, width - first * step, step)
    }
    // Rounds the corners: a monotone curve through the points (Fritsch-Carlson), so it never swings
    // above or below its two neighbours (no made-up peaks, never under the base line). 4 short pieces
    // between two values: about 240 points for 60 values, still one cheap line for the graphics chip.
    function curve(ys, x0, step) {
        const n = ys.length, d = [], m = []
        for (let k = 0; k < n - 1; ++k)
            d.push((ys[k + 1] - ys[k]) / step)
        for (let k = 0; k < n; ++k)
            m.push(k === 0 ? d[0] : k === n - 1 ? d[n - 2] : d[k - 1] * d[k] <= 0 ? 0 : (d[k - 1] + d[k]) / 2)
        for (let k = 0; k < n - 1; ++k) {
            if (d[k] === 0) {
                m[k] = 0
                m[k + 1] = 0
            } else {
                const a = m[k] / d[k], b = m[k + 1] / d[k], s = a * a + b * b
                if (s > 9) {
                    const t = 3 / Math.sqrt(s)
                    m[k] = t * a * d[k]
                    m[k + 1] = t * b * d[k]
                }
            }
        }
        const pieces = 4, out = [Qt.point(x0, ys[0])]
        for (let k = 0; k < n - 1; ++k)
            for (let p = 1; p <= pieces; ++p) {
                const t = p / pieces, t2 = t * t, t3 = t2 * t
                const y = (2 * t3 - 3 * t2 + 1) * ys[k] + (t3 - 2 * t2 + t) * step * m[k]
                        + (-2 * t3 + 3 * t2) * ys[k + 1] + (t3 - t2) * step * m[k + 1]
                out.push(Qt.point(x0 + (k + t) * step, y))
            }
        return out
    }
    function area(points) {
        return points.length ? [Qt.point(points[0].x, height)].concat(points, [Qt.point(width, height)]) : []
    }
    function widthOf(i) { return series[i] && series[i].width ? series[i].width : lineWidth }
    function tone(i) { return series[i] ? series[i].color : "transparent" }
    function shade(i, alpha) {
        if (!series[i] || !series[i].fill)
            return "transparent"
        const c = Qt.color(series[i].color)
        return Qt.rgba(c.r, c.g, c.b, alpha)
    }
    readonly property var lines: [line(0), line(1), line(2), line(3)]

    Repeater {
        model: chart.gridLines + 1
        delegate: Rectangle {
            required property int index
            width: chart.width
            height: 1
            y: chart.gridLines ? Math.round(index * (chart.height - 1) / chart.gridLines) : chart.height - 1
            color: Tokens.line
        }
    }

    Text {
        visible: chart.scaleText !== ""
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.topMargin: 4
        text: chart.scaleText
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSmall
    }

    Shape {
        anchors.fill: parent
        // Default renderer on purpose: Shape.CurveRenderer (smooth edges) draws nothing on the Trio's
        // Mali-450 and logs no error (test screens, 11 Dec); the smoothing above keeps the steps small.
        asynchronous: true
        ShapePath {
            strokeColor: "transparent"
            fillGradient: LinearGradient {
                x1: 0; y1: 0; x2: 0; y2: chart.height
                GradientStop { position: 0; color: chart.shade(0, 0.30) }
                GradientStop { position: 1; color: chart.shade(0, 0) }
            }
            PathPolyline { path: chart.area(chart.lines[0]) }
        }
        ShapePath {
            strokeColor: chart.tone(0); strokeWidth: chart.widthOf(0); fillColor: "transparent"
            joinStyle: ShapePath.RoundJoin; capStyle: ShapePath.RoundCap
            PathPolyline { path: chart.lines[0] }
        }
        ShapePath {
            strokeColor: chart.tone(1); strokeWidth: chart.widthOf(1); fillColor: "transparent"
            joinStyle: ShapePath.RoundJoin; capStyle: ShapePath.RoundCap
            PathPolyline { path: chart.lines[1] }
        }
        ShapePath {
            strokeColor: chart.tone(2); strokeWidth: chart.widthOf(2); fillColor: "transparent"
            joinStyle: ShapePath.RoundJoin; capStyle: ShapePath.RoundCap
            PathPolyline { path: chart.lines[2] }
        }
        ShapePath {
            strokeColor: chart.tone(3); strokeWidth: chart.widthOf(3); fillColor: "transparent"
            joinStyle: ShapePath.RoundJoin; capStyle: ShapePath.RoundCap
            PathPolyline { path: chart.lines[3] }
        }
    }

    // The newest value: a still dot (never pulses), with its bubble
    Rectangle {
        id: dot
        readonly property var last: chart.lines[0].length ? chart.lines[0][chart.lines[0].length - 1] : null
        visible: chart.showDot && last !== null
        width: chart.lineWidth * 3 + 1
        height: width
        radius: width / 2
        x: last ? last.x - width / 2 : 0
        y: last ? last.y - height / 2 : 0
        color: Tokens.textPrimary
        antialiasing: true
    }
    Rectangle {
        visible: dot.visible && chart.dotText !== ""
        width: bubbleText.implicitWidth + 2 * Tokens.spaceXS + 4
        height: bubbleText.implicitHeight + 4
        radius: Tokens.radiusS
        x: dot.last ? Math.max(0, Math.min(chart.width - width, dot.last.x - width + dot.width)) : 0
        // above the dot, or under it when the line is near the top
        readonly property real above: dot.last ? dot.last.y - dot.height / 2 - Tokens.spaceXS - height : 0
        y: !dot.last ? 0 : above >= 0 ? above : dot.last.y + dot.height / 2 + Tokens.spaceXS
        color: chart.tone(0)
        Text {
            id: bubbleText
            anchors.centerIn: parent
            text: chart.dotText
            color: Tokens.background
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            font.weight: Tokens.weightSemibold
        }
    }
}
