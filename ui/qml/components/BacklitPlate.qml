import QtQuick
import QtQuick.Shapes
import NoNameOS

// Home's tiles, style D "Backlit" (owner, 30 Nov; mockup https://claude.ai/artifact/Aw1YSRDpGqYLc1mBULwZCw):
// a dark plate lit from below in the channel's or app's colour, like a TV with a light behind it, a faint
// edge, and a thin bright line at the bottom. Used by Favourites, Recently watched and Apps on Home.
// Also style B "Channel colour" (owner, 30 Nov, trying it after D): the whole tile in its colour with a soft
// light from the top corner. Which one: Tokens.homeTileLook ("colour" or "backlit"; a skin can set it).
// Style "flat" (Home app tiles "Flat launcher", owner 5 Dec): one flat colour, nothing else.
// Drawn by the graphics chip (15 Dec, owner: tiles came late on the Zero 4K when each tile painted with Canvas on
// the processor): Rectangles for the plain colour, the dark plate's shade and the faint edge; the soft light is a
// QtQuick Shapes radial fill (GeometryRenderer only: the CurveRenderer draws nothing on Mali-450), stretched into an
// ellipse by drawing the shape squeezed (corners as ellipses) and scaling it (fillTransform is not honoured by the
// software renderer). Drawn small and enlarged (unit, below). No shader, no blur, nothing animated; follows colour
// and theme changes by itself.
Item {
    id: plate
    property color tint: Tokens.accent
    property real radius: Tokens.radiusM
    property string look: Tokens.homeTileLook
    // Backlit: the light from below (off: the dark plate only; Home's app tiles in Midnight, owner 13 Dec)
    property bool lit: true
    readonly property bool rtl: Language.rtl
    readonly property real r: Math.max(0, Math.min(radius, height / 2))
    readonly property bool shown: width > 0 && height > 0
    readonly property bool flat: look === "flat"
    readonly property bool colour: look === "colour"
    readonly property color colourTone: Qt.lighter(tint, Tokens.homeColourLift)

    function rgba(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a)
    }

    // The light's rounded rectangle, squeezed: corners as ellipses (rw wide, rh high), as points (8 steps a
    // corner, under a quarter of a pixel off): Qt turns an arc this small into one straight line.
    function outline(w, h, rw, rh) {
        const points = []
        const corners = [[w - rw, rh, -90], [w - rw, h - rh, 0], [rw, h - rh, 90], [rw, rh, 180]]
        for (const [x, y, from] of corners) {
            for (let i = 0; i <= 8; ++i) {
                const a = (from + i * 11.25) * Math.PI / 180
                points.push(Qt.point(x + rw * Math.cos(a), y + rh * Math.sin(a)))
            }
        }
        points.push(points[0])
        return points
    }

    // flat: one colour; colour: its lifted colour under the light; backlit: the dark plate
    Rectangle {
        anchors.fill: parent
        visible: plate.shown
        radius: plate.r
        antialiasing: true
        color: plate.flat ? plate.tint : plate.colour ? plate.colourTone : "transparent"
        gradient: plate.flat || plate.colour ? null : base
        Gradient {
            id: base
            GradientStop { position: 0; color: Qt.lighter(Tokens.surfaceSolid, 1.12) }
            GradientStop { position: 1; color: Qt.darker(Tokens.surfaceSolid, 1.35) }
        }
    }
    // The soft light (colour: from the top corner at the end of the reading side; backlit: from below in the
    // tile's colour; backlit without lit: a neutral light from the top-left corner)
    // centre (cx, cy), radius rx, stretched sy times in height (as the old Canvas drawing: translate + scale)
    readonly property real cx: colour ? (rtl ? width * 0.12 : width * 0.88) : lit ? width / 2 : width * 0.12
    readonly property real cy: colour ? 0 : lit ? height * 1.15 : -height * 0.1
    readonly property real rx: Math.max(1, colour ? width * 1.3 : lit ? width * 0.85 : width * 0.9)
    readonly property real sy: Math.max(0.01, (colour ? height * 1.5 : lit ? height * 1.35 : height * 1.2) / rx)
    // Drawn so that the light's radius is always 8, then enlarged unit times: the Mali-450 (Trio, SF8008, Ustym)
    // calculates pixels in half precision (largest number 65504) and Qt's radial fill multiplies the radius by
    // itself twice. At the tile's real size it broke and the whole tile got the brightest tone (Trio, 15 Dec).
    readonly property real unit: rx / 8
    Shape {
        id: lightShape
        visible: plate.shown && !plate.flat
        width: plate.width / plate.unit
        height: plate.height / plate.sy / plate.unit
        transform: Scale { xScale: plate.unit; yScale: plate.sy * plate.unit }
        preferredRendererType: Shape.GeometryRenderer
        antialiasing: true
        ShapePath {
            id: light
            readonly property real w: lightShape.width
            readonly property real rw: plate.r / plate.unit
            readonly property real h: lightShape.height
            readonly property real ry: plate.r / plate.sy / plate.unit
            readonly property color glowTone: Qt.lighter(plate.tint, Tokens.homeBacklightLift)
            readonly property real strength: Tokens.homeBacklight * 0.6
            strokeColor: "transparent"
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: plate.cx / plate.unit; centerY: plate.cy / plate.sy / plate.unit; centerRadius: 8
                focalX: centerX; focalY: centerY; focalRadius: 0
                GradientStop {
                    position: 0
                    color: plate.colour ? Qt.tint(plate.colourTone, plate.rgba(Tokens.textPrimary, 0.28))
                         : plate.lit ? plate.rgba(light.glowTone, light.strength) : plate.rgba(Tokens.textPrimary, 0.13)
                }
                GradientStop {
                    position: plate.colour ? 0.42 : 0.5
                    color: plate.colour ? plate.colourTone
                         : plate.lit ? plate.rgba(light.glowTone, light.strength * 0.5) : plate.rgba(Tokens.textPrimary, 0.05)
                }
                GradientStop {
                    position: plate.lit && !plate.colour ? 0.85 : 0.99
                    color: plate.colour ? Qt.darker(plate.colourTone, 1.8)
                         : plate.lit ? plate.rgba(light.glowTone, 0) : plate.rgba(Tokens.textPrimary, 0.001)
                }
                GradientStop {
                    position: 1
                    color: plate.colour ? Qt.darker(plate.colourTone, 1.8)
                         : plate.rgba(plate.lit ? light.glowTone : Tokens.textPrimary, 0)
                }
            }
            PathPolyline { path: plate.outline(light.w, light.h, light.rw, light.ry) }
        }
    }
    // a faint edge all round (not on the flat tiles)
    Rectangle {
        anchors.fill: parent
        visible: plate.shown && !plate.flat
        radius: plate.r
        color: "transparent"
        antialiasing: true
        border.width: 1
        border.color: plate.rgba(Tokens.textPrimary, Tokens.homeCardEdge)
    }
}
