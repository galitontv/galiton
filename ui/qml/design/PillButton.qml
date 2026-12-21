import QtQuick
import NoNameOS

// A button with round ends (or the theme's button corners, Tokens.radiusButton): light when focused (lift and glow, no ring), dark otherwise.
// Only draws; the screen or a ButtonRow decides focus and what OK does.
Focusable {
    id: button

    property string text: ""

    width: label.implicitWidth + 2 * Tokens.spaceL
    height: 76
    radius: Tokens.buttonRadius(height)
    showRing: false

    Rectangle {
        anchors.fill: parent
        radius: Tokens.buttonRadius(height)
        color: button.focused ? Tokens.textPrimary : Tokens.surface2
    }
    Text {
        id: label
        anchors.centerIn: parent
        text: button.text
        color: button.focused ? Tokens.background : Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLabel
        font.weight: Tokens.weightMedium
    }
}
