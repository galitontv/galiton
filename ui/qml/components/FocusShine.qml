import QtQuick
import QtQuick.Shapes
import NoNameOS

// The light band on the top of a focused tile (DECISIONS "Apps screens redesign", focus effects): a fixed
// picture, only built while active (the focused tile), never animated, no blur or shader. Costs one
// gradient rectangle on screen at a time.
// Also FocusShine.GlassCard (owner, 13 Dec): the Broadcast infobar's liquid glass picon card for Home's tiles
// ("Liquid glass" tiles): one even see-through tint (no gradient) and the edge light (GlassRim). The video
// under our layer cannot be blurred: the glass is tint and edges only. Same look as BroadcastInfobar's CardBack.
Loader {
    id: shine
    property int radius: Tokens.radiusL
    active: false
    sourceComponent: Rectangle {
        radius: shine.radius
        gradient: Gradient {
            GradientStop { position: 0; color: Tokens.withAlpha(Tokens.sheen, 0.24) }
            GradientStop { position: 0.4; color: Tokens.withAlpha(Tokens.sheen, 0.05) }
            GradientStop { position: 0.55; color: "transparent" }
        }
    }

    // The edge light alone (owner, 13 Dec): Classic tiles get it over their colours, GlassCard over its tint.
    // Drawn by the graphics chip (TileRimShape, 15 Dec).
    component GlassRim: TileRimShape {}

    // "Colour glass" tiles (owner, 22 Dec): the same see-through card with a glow of the tile's own colour from
    // the top right, and no edge light. Drawn by the graphics chip, like GlassRim.
    component GlowCard: Rectangle {
        id: glow
        property color tone: Tokens.accent
        property bool dark: false
        // The selected tile: a "Dark" tile shows its colour only then (owner, 22 Dec)
        property bool lit: false
        readonly property color lifted: Qt.rgba(Math.min(1, tone.r * 1.7 + 0.08), Math.min(1, tone.g * 1.7 + 0.08),
                                                Math.min(1, tone.b * 1.7 + 0.08), 1)
        radius: Tokens.radiusM
        // "Dark" (owner, 22 Dec, from a reference picture): a quiet diagonal fade, lighter at the
        // top left, with a hair of an edge
        color: dark ? "transparent" : Tokens.withAlpha(Tokens.textPrimary, 0.12)
        Shape {
            anchors.fill: parent
            visible: glow.dark
            preferredRendererType: Shape.GeometryRenderer
            antialiasing: true
            ShapePath {
                strokeColor: "transparent"
                strokeWidth: -1
                fillGradient: LinearGradient {
                    x1: 0
                    y1: 0
                    x2: glow.width
                    y2: glow.height
                    GradientStop { position: 0; color: Tokens.tileDarkTop }
                    GradientStop { position: 1; color: Tokens.tileDarkBottom }
                }
                PathRectangle { width: glow.width; height: glow.height; radius: glow.radius }
            }
        }
        Shape {
            visible: !glow.dark || glow.lit
            anchors.fill: parent
            preferredRendererType: Shape.GeometryRenderer
            antialiasing: true
            ShapePath {
                strokeColor: "transparent"
                strokeWidth: -1
                // Linear, not radial: a radial one comes out flat on the Trio's Mali-450
                fillGradient: LinearGradient {
                    x1: glow.width
                    y1: 0
                    x2: glow.width * 0.55
                    y2: glow.height * 1.25
                    GradientStop { position: 0; color: Tokens.withAlpha(glow.lifted, 0.65) }
                    GradientStop { position: 0.3; color: Tokens.withAlpha(glow.lifted, 0.36) }
                    GradientStop { position: 0.65; color: Tokens.withAlpha(glow.lifted, 0.15) }
                    GradientStop { position: 1; color: Tokens.withAlpha(glow.lifted, 0.08) }
                }
                PathRectangle { width: glow.width; height: glow.height; radius: glow.radius }
            }
        }
        Rectangle {
            anchors.fill: parent
            visible: glow.dark
            radius: glow.radius
            color: "transparent"
            border.width: 1
            border.color: Tokens.withAlpha(Tokens.textPrimary, 0.07)
        }
    }

    component GlassCard: Rectangle {
        id: glass
        radius: Tokens.radiusM
        clip: true
        color: Tokens.withAlpha(Tokens.textPrimary, 0.12)
        GlassRim {
            anchors.fill: parent
            radius: glass.radius
        }
    }
}
