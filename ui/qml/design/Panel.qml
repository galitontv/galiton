import QtQuick
import NoNameOS

// A rounded see-through panel with a thin line, the basic box of a screen. Content goes inside,
// `padding` in from every side (anchors.fill: parent fills the inside).
// tone: "surface" (default) or "raised" (a step lighter, for notes inside a screen).
Rectangle {
    id: panel

    property int padding: Tokens.spaceXL
    property string tone: "surface"
    default property alias content: inside.data

    radius: tone === "raised" ? Tokens.radiusM : Tokens.radiusL
    color: tone === "raised" ? Tokens.surface2 : Tokens.surface
    border.color: tone === "raised" ? "transparent" : Tokens.line

    Item {
        id: inside
        anchors.fill: parent
        anchors.margins: panel.padding
    }
}
