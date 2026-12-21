import QtQuick
import QtQuick.Shapes
import NoNameOS

// A round gauge (Box health app): a grey track and a coloured arc for value (0 to 1), clockwise from
// startAngle over span degrees (a full ring from the top by default; Temperature uses an open gauge,
// 270 degrees with the gap at the bottom). under / underTone: a second arc drawn first, under the value
// (Memory: in use + cache). zones: thin marks just outside the track, [[from, to, color], ...] as
// parts of 0..1 (Temperature: normal, warm, hot). Content (the number) goes inside, centred. Drawn by
// the graphics chip (Qt Quick Shapes), changed only when a value or colour changes; never mirrored.
Item {
    id: ring

    property real value: 0
    property color tone: Tokens.ok
    property real under: 0
    property color underTone: Tokens.textSecondary
    property real thickness: 14
    property real startAngle: -90
    property real span: 360
    property var zones: []
    default property alias content: inside.data
    readonly property real zoneGap: zones.length ? 10 : 0
    readonly property real radius: Math.max(0, (Math.min(width, height) - thickness) / 2 - zoneGap)

    LayoutMirroring.enabled: false

    function part(v) { return Math.max(0, Math.min(1, v)) }
    function zone(i, key) {
        const z = zones[i]
        if (!z)
            return key === "color" ? "transparent" : 0
        return key === "from" ? z[0] : key === "to" ? z[1] : z[2]
    }

    Shape {
        anchors.fill: parent
        asynchronous: true
        ShapePath {
            strokeColor: Tokens.surface2; strokeWidth: ring.thickness; fillColor: "transparent"
            capStyle: ring.span < 360 ? ShapePath.RoundCap : ShapePath.FlatCap
            PathAngleArc {
                centerX: ring.width / 2; centerY: ring.height / 2
                radiusX: ring.radius; radiusY: ring.radius
                startAngle: ring.startAngle; sweepAngle: ring.span
            }
        }
        ShapePath {
            strokeColor: ring.under > 0 ? ring.underTone : "transparent"; strokeWidth: ring.thickness
            fillColor: "transparent"; capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: ring.width / 2; centerY: ring.height / 2
                radiusX: ring.radius; radiusY: ring.radius
                startAngle: ring.startAngle; sweepAngle: ring.span * ring.part(ring.under)
            }
        }
        ShapePath {
            strokeColor: ring.value > 0 ? ring.tone : "transparent"; strokeWidth: ring.thickness
            fillColor: "transparent"; capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: ring.width / 2; centerY: ring.height / 2
                radiusX: ring.radius; radiusY: ring.radius
                startAngle: ring.startAngle; sweepAngle: ring.span * ring.part(ring.value)
            }
        }
        // Up to three zone marks (fixed paths: a Shape cannot repeat its paths)
        ShapePath {
            strokeColor: ring.zone(0, "color"); strokeWidth: 4; fillColor: "transparent"
            PathAngleArc {
                centerX: ring.width / 2; centerY: ring.height / 2
                radiusX: ring.radius + ring.thickness / 2 + 8; radiusY: radiusX
                startAngle: ring.startAngle + ring.span * ring.zone(0, "from") + 1
                sweepAngle: Math.max(0, ring.span * (ring.zone(0, "to") - ring.zone(0, "from")) - 2)
            }
        }
        ShapePath {
            strokeColor: ring.zone(1, "color"); strokeWidth: 4; fillColor: "transparent"
            PathAngleArc {
                centerX: ring.width / 2; centerY: ring.height / 2
                radiusX: ring.radius + ring.thickness / 2 + 8; radiusY: radiusX
                startAngle: ring.startAngle + ring.span * ring.zone(1, "from") + 1
                sweepAngle: Math.max(0, ring.span * (ring.zone(1, "to") - ring.zone(1, "from")) - 2)
            }
        }
        ShapePath {
            strokeColor: ring.zone(2, "color"); strokeWidth: 4; fillColor: "transparent"
            PathAngleArc {
                centerX: ring.width / 2; centerY: ring.height / 2
                radiusX: ring.radius + ring.thickness / 2 + 8; radiusY: radiusX
                startAngle: ring.startAngle + ring.span * ring.zone(2, "from") + 1
                sweepAngle: Math.max(0, ring.span * (ring.zone(2, "to") - ring.zone(2, "from")) - 2)
            }
        }
    }

    Item {
        id: inside
        anchors.fill: parent
    }
}
