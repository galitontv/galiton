import QtQuick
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
