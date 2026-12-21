import QtQuick
import QtQuick.Shapes
import NoNameOS

// FocusShine.GlassRim, drawn by the graphics chip (15 Dec; before: a Canvas per tile, painted by the processor):
// a faint 1 px rim is a Rectangle border, the bright 2 px rim a ring (two rounded rectangles,
// odd-even fill) filled with the same conical fade. QtQuick Shapes with its GeometryRenderer (never the
// CurveRenderer: it draws nothing on the Trio's Mali-450). Calmer on Midnight's dark backlit tiles (calm, owner 13 Dec):
// rim 0.06 / corners 0.30 instead of 0.12 / 0.55.
Item {
    id: rim
    property real radius: Tokens.radiusM
    property color tone: Tokens.textPrimary
    property bool calm: false
    readonly property real outerRadius: Math.max(0, Math.min(radius, height / 2))

    Rectangle {
        anchors.fill: parent
        visible: rim.width > 4 && rim.height > 4
        radius: rim.outerRadius
        color: "transparent"
        border.width: 1
        border.color: Tokens.withAlpha(rim.tone, rim.calm ? 0.06 : 0.12)
        antialiasing: true
    }
    Shape {
        anchors.fill: parent
        visible: rim.width > 4 && rim.height > 4
        preferredRendererType: Shape.GeometryRenderer
        antialiasing: true
        ShapePath {
            strokeColor: "transparent"
            strokeWidth: -1
            fillRule: ShapePath.OddEvenFill
            readonly property real a: (rim.calm ? 0.30 : 0.55)
            fillGradient: ConicalGradient {
                centerX: rim.width / 2
                centerY: rim.height / 2
                angle: 145
                GradientStop { position: 0; color: Tokens.withAlpha(rim.tone, rimPath.a) }
                GradientStop { position: 0.13; color: Tokens.withAlpha(rim.tone, rimPath.a * 0.08) }
                GradientStop { position: 0.37; color: Tokens.withAlpha(rim.tone, rimPath.a * 0.08) }
                GradientStop { position: 0.5; color: Tokens.withAlpha(rim.tone, rimPath.a) }
                GradientStop { position: 0.63; color: Tokens.withAlpha(rim.tone, rimPath.a * 0.08) }
                GradientStop { position: 0.87; color: Tokens.withAlpha(rim.tone, rimPath.a * 0.08) }
                GradientStop { position: 1; color: Tokens.withAlpha(rim.tone, rimPath.a) }
            }
            id: rimPath
            PathRectangle { x: 0; y: 0; width: rim.width; height: rim.height; radius: rim.outerRadius }
            PathRectangle { x: 2; y: 2; width: rim.width - 4; height: rim.height - 4; radius: Math.max(0, rim.outerRadius - 2) }
        }
    }
}
